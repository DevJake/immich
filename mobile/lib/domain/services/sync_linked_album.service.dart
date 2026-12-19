import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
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
    final links = await _linkMirroredAlbums(await _localAlbumRepository.getAll(), userId);

    await Future.wait(
      links.entries.map((link) async {
        final MapEntry(key: localAlbum, value: linkedRemoteAlbumId) = link;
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
        final assetIds = await _remoteAssetRepository.getMirrorableAssetIds(unlinkedAssetIds);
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

  Future<void> manageLinkedAlbums(List<LocalAlbum> localAlbums, String ownerId) async {
    await _linkMirroredAlbums(localAlbums, ownerId);
  }

  Future<Map<LocalAlbum, String>> _linkMirroredAlbums(List<LocalAlbum> localAlbums, String ownerId) async {
    final links = <LocalAlbum, String>{};
    try {
      for (final album in localAlbums.where(_mirrorPolicy.shouldMirror)) {
        final linkedRemoteAlbumId = await _processLocalAlbum(album, ownerId);
        if (linkedRemoteAlbumId != null) {
          links[album] = linkedRemoteAlbumId;
        }
      }
    } catch (error, stackTrace) {
      _log.severe("Error managing linked albums", error, stackTrace);
    }
    return links;
  }

  /// Processes a single local album to ensure proper linking with remote albums
  Future<String?> _processLocalAlbum(LocalAlbum localAlbum, String ownerId) {
    final hasLinkedRemoteAlbum = localAlbum.linkedRemoteAlbumId != null;

    if (hasLinkedRemoteAlbum) {
      return _handleLinkedAlbum(localAlbum);
    } else {
      return _handleUnlinkedAlbum(localAlbum, ownerId);
    }
  }

  /// Handles albums that are already linked to a remote album
  Future<String?> _handleLinkedAlbum(LocalAlbum localAlbum) async {
    final remoteAlbumId = localAlbum.linkedRemoteAlbumId!;
    final remoteAlbum = await _remoteAlbumRepository.get(remoteAlbumId);

    final remoteAlbumExists = remoteAlbum != null;
    if (!remoteAlbumExists) {
      await _localAlbumRepository.unlinkRemoteAlbum(localAlbum.id);
      return null;
    }
    return remoteAlbumId;
  }

  /// Handles albums that are not linked to any remote album
  Future<String> _handleUnlinkedAlbum(LocalAlbum localAlbum, String ownerId) async {
    final existingRemoteAlbum = await _remoteAlbumRepository.getByName(localAlbum.name, ownerId);

    if (existingRemoteAlbum != null) {
      return _linkToExistingRemoteAlbum(localAlbum, existingRemoteAlbum);
    } else {
      return _createAndLinkNewRemoteAlbum(localAlbum);
    }
  }

  /// Links a local album to an existing remote album
  Future<String> _linkToExistingRemoteAlbum(LocalAlbum localAlbum, dynamic existingRemoteAlbum) async {
    await _localAlbumRepository.linkRemoteAlbum(localAlbum.id, existingRemoteAlbum.id);
    return existingRemoteAlbum.id;
  }

  /// Creates a new remote album and links it to the local album
  Future<String> _createAndLinkNewRemoteAlbum(LocalAlbum localAlbum) async {
    dPrint(() => "Creating new remote album for local album: ${localAlbum.name}");
    final newRemoteAlbum = await _albumApiRepository.createDriftAlbum(
      localAlbum.name,
      _storeService.get(StoreKey.currentUser),
      assetIds: [],
    );
    await _remoteAlbumRepository.create(newRemoteAlbum, []);
    await _localAlbumRepository.linkRemoteAlbum(localAlbum.id, newRemoteAlbum.id);
    return newRemoteAlbum.id;
  }
}
