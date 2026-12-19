import 'dart:async';
import 'dart:math';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/album_mirror_policy.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/remote_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/remote_asset.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/repositories/album_api_repository.dart';
import 'package:immich_mobile/utils/debug_print.dart';
import 'package:logging/logging.dart';

final syncLinkedAlbumServiceProvider = Provider((ref) {
  final db = ref.watch(driftProvider);
  return SyncLinkedAlbumService(
    db.localAlbumRepository,
    db.remoteAlbumRepository,
    db.remoteAssetRepository,
    ref.watch(albumApiRepositoryProvider),
    ref.watch(storeServiceProvider),
  );
});

class SyncLinkedAlbumService {
  final LocalAlbumRepository _localAlbumRepository;
  final RemoteAlbumRepository _remoteAlbumRepository;
  final RemoteAssetRepository _remoteAssetRepository;
  final AlbumApiRepository _albumApiRepository;
  final StoreService _storeService;
  final AlbumMirrorPolicy _mirrorPolicy;

  SyncLinkedAlbumService(
    this._localAlbumRepository,
    this._remoteAlbumRepository,
    this._remoteAssetRepository,
    this._albumApiRepository,
    this._storeService, {
    this._mirrorPolicy = const AlbumMirrorPolicy(),
  });

  final _log = Logger("SyncLinkedAlbumService");

  Future<void> syncLinkedAlbums(String userId, {Completer<void>? cancellation}) async {
    await manageLinkedAlbums(await _localAlbumRepository.getAll(), userId);
    final mirroredAlbums = (await _mirroredAlbums()).where((album) => album.linkedRemoteAlbumId != null);

    await Future.wait(
      mirroredAlbums.map((localAlbum) async {
        final linkedRemoteAlbumId = localAlbum.linkedRemoteAlbumId!;
        final remoteAlbum = await _remoteAlbumRepository.get(linkedRemoteAlbumId);
        if (remoteAlbum == null) {
          _log.warning("Linked remote album not found for ID: $linkedRemoteAlbumId");
          return;
        }

        final unlinkedAssetIds = await _remoteAlbumRepository.getLinkedAssetIds(
          userId,
          localAlbum.id,
          linkedRemoteAlbumId,
        );
        final assetIds = await _onlyTimelineAssets(unlinkedAssetIds);
        _log.fine("Syncing ${assetIds.length} assets to remote album: ${remoteAlbum.name}");
        if (assetIds.isNotEmpty) {
          final album = await _albumApiRepository.addAssets(
            remoteAlbum.id,
            assetIds,
            abortTrigger: cancellation?.future,
          );
          await _remoteAlbumRepository.addAssets(remoteAlbum.id, album.added);
        }
      }),
    );
  }

  Future<List<LocalAlbum>> _mirroredAlbums() async =>
      (await _localAlbumRepository.getAll()).where(_mirrorPolicy.shouldMirror).toList();

  static const _visibilityLookupChunk = 500;

  Future<List<String>> _onlyTimelineAssets(List<String> remoteAssetIds) async {
    final timelineIds = <String>[];
    for (var start = 0; start < remoteAssetIds.length; start += _visibilityLookupChunk) {
      final chunk = remoteAssetIds.sublist(start, min(start + _visibilityLookupChunk, remoteAssetIds.length));
      final notOnTimeline = await _remoteAssetRepository.watchDeletedAssetIds(chunk, AssetVisibility.timeline).first;
      timelineIds.addAll(chunk.where((id) => !notOnTimeline.contains(id)));
    }
    return timelineIds;
  }

  Future<void> manageLinkedAlbums(List<LocalAlbum> localAlbums, String ownerId) async {
    try {
      for (final album in localAlbums.where(_mirrorPolicy.shouldMirror)) {
        await _processLocalAlbum(album, ownerId);
      }
    } catch (error, stackTrace) {
      _log.severe("Error managing linked albums", error, stackTrace);
    }
  }

  /// Processes a single local album to ensure proper linking with remote albums
  Future<void> _processLocalAlbum(LocalAlbum localAlbum, String ownerId) {
    final hasLinkedRemoteAlbum = localAlbum.linkedRemoteAlbumId != null;

    if (hasLinkedRemoteAlbum) {
      return _handleLinkedAlbum(localAlbum);
    } else {
      return _handleUnlinkedAlbum(localAlbum, ownerId);
    }
  }

  /// Handles albums that are already linked to a remote album
  Future<void> _handleLinkedAlbum(LocalAlbum localAlbum) async {
    final remoteAlbumId = localAlbum.linkedRemoteAlbumId!;
    final remoteAlbum = await _remoteAlbumRepository.get(remoteAlbumId);

    final remoteAlbumExists = remoteAlbum != null;
    if (!remoteAlbumExists) {
      return _localAlbumRepository.unlinkRemoteAlbum(localAlbum.id);
    }
  }

  /// Handles albums that are not linked to any remote album
  Future<void> _handleUnlinkedAlbum(LocalAlbum localAlbum, String ownerId) async {
    final existingRemoteAlbum = await _remoteAlbumRepository.getByName(localAlbum.name, ownerId);

    if (existingRemoteAlbum != null) {
      return _linkToExistingRemoteAlbum(localAlbum, existingRemoteAlbum);
    } else {
      return _createAndLinkNewRemoteAlbum(localAlbum);
    }
  }

  /// Links a local album to an existing remote album
  Future<void> _linkToExistingRemoteAlbum(LocalAlbum localAlbum, dynamic existingRemoteAlbum) {
    return _localAlbumRepository.linkRemoteAlbum(localAlbum.id, existingRemoteAlbum.id);
  }

  /// Creates a new remote album and links it to the local album
  Future<void> _createAndLinkNewRemoteAlbum(LocalAlbum localAlbum) async {
    dPrint(() => "Creating new remote album for local album: ${localAlbum.name}");
    final newRemoteAlbum = await _albumApiRepository.createDriftAlbum(
      localAlbum.name,
      _storeService.get(StoreKey.currentUser),
      assetIds: [],
    );
    await _remoteAlbumRepository.create(newRemoteAlbum, []);
    return _localAlbumRepository.linkRemoteAlbum(localAlbum.id, newRemoteAlbum.id);
  }
}
