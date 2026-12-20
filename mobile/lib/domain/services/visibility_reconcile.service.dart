import 'package:collection/collection.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/repositories/asset_api.repository.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:logging/logging.dart';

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
      if (visibility == AssetVisibility.locked) {
        await _assetApiRepository.markDeviceImports(chunk);
      }
      await _assetApiRepository.update(chunk, visibility: Option.some(visibility));
      await _backupRepository.setRemoteVisibility(chunk, visibility);
    }
  }
}
