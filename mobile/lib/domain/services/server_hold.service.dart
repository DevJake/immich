import 'package:collection/collection.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/repositories/asset_api.repository.dart';
import 'package:logging/logging.dart';

final serverHoldServiceProvider = Provider(
  (ref) => ServerHoldService(ref.watch(driftProvider).backupRepository, ref.watch(assetApiRepositoryProvider), Store),
);

class ServerHoldService {
  ServerHoldService(this._backupRepository, this._assetApiRepository, this._store, {this._now = DateTime.now});

  static const repeatAfter = Duration(days: 1);
  static const _checkSize = 5000;

  final BackupRepository _backupRepository;
  final AssetApiRepository _assetApiRepository;
  final StoreService _store;
  final DateTime Function() _now;
  final Logger _log = Logger('ServerHoldService');

  Future<void> recheck(String userId) async {
    final believed = await _backupRepository.getChecksumsBelievedUploaded(userId);
    for (final slice in believed.entries.slices(_checkSize)) {
      final missing = await _assetApiRepository.findMissing(Map.fromEntries(slice));
      if (missing.isNotEmpty) {
        _log.severe('The server no longer holds ${missing.length} photos, queueing them again');
        await _backupRepository.forgetRemoteAssets(missing);
      }
    }
    await _store.put(StoreKey.lastServerHoldCheckAt, _now());
  }

  Future<void> recheckDaily(String userId) async {
    try {
      final last = _store.tryGet(StoreKey.lastServerHoldCheckAt);
      if (last == null || _now().difference(last) >= repeatAfter) {
        await recheck(userId);
      }
    } catch (error, stackTrace) {
      _log.warning('Could not ask the server which photos it holds', error, stackTrace);
    }
  }
}
