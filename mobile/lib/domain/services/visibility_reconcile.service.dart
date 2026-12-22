import 'dart:io';

import 'package:collection/collection.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/repositories/asset_api.repository.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart' show ApiException;

final visibilityReconcileServiceProvider = Provider(
  (ref) => VisibilityReconcileService(ref.watch(driftProvider).backupRepository, ref.watch(assetApiRepositoryProvider)),
);

class VisibilityReconcileService {
  static const _updateChunkSize = 500;

  final BackupRepository _backupRepository;
  final AssetApiRepository _assetApiRepository;
  final Logger _log = Logger('VisibilityReconcileService');

  VisibilityReconcileService(this._backupRepository, this._assetApiRepository);

  Future<void> reconcile(String userId) async {
    await _move(await _backupRepository.getRemoteIdsToLock(userId), AssetVisibility.locked);
    await _move(await _backupRepository.getSafetyNetRemoteIdsInRegisteredAlbums(userId), AssetVisibility.timeline);
  }

  Future<void> reconcileSafely(String userId) async {
    try {
      await reconcile(userId);
    } catch (error, stackTrace) {
      _log.warning('Could not reconcile server visibility with the device', error, stackTrace);
    }
  }

  Future<void> _move(List<String> remoteIds, AssetVisibility visibility) async {
    for (final chunk in remoteIds.slices(_updateChunkSize)) {
      _log.info('Moving ${chunk.length} assets to ${visibility.name}');
      await _moveAllAccepted(chunk, visibility);
    }
  }

  Future<void> _moveAllAccepted(List<String> remoteIds, AssetVisibility visibility) async {
    try {
      await _moveTogether(remoteIds, visibility);
    } on ApiException catch (error, stackTrace) {
      if (!_isRefusal(error)) {
        rethrow;
      }
      if (remoteIds.length == 1) {
        _log.warning('The server refused to move ${remoteIds.single} to ${visibility.name}', error, stackTrace);
        return;
      }
      for (final half in remoteIds.slices((remoteIds.length / 2).ceil())) {
        await _moveAllAccepted(half, visibility);
      }
    }
  }

  static bool _isRefusal(ApiException error) =>
      error.innerException == null &&
      error.code >= HttpStatus.badRequest &&
      error.code < HttpStatus.internalServerError &&
      error.code != HttpStatus.unauthorized &&
      error.code != HttpStatus.tooManyRequests;

  Future<void> _moveTogether(List<String> remoteIds, AssetVisibility visibility) async {
    if (visibility == AssetVisibility.locked) {
      await _assetApiRepository.markDeviceImports(remoteIds);
    }
    await _assetApiRepository.update(remoteIds, visibility: Option.some(visibility));
    await _backupRepository.setRemoteVisibility(remoteIds, visibility);
  }
}
