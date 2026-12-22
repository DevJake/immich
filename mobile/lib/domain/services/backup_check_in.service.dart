import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/backup/backup_check_in.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/repositories/backup_check_in_api.repository.dart';
import 'package:logging/logging.dart';

class BackupCheckInService {
  BackupCheckInService(
    this._repository,
    this._store, {
    required this._visibleWaiting,
    required this._privateWaiting,
    required this._visibleRefused,
    required this._visibleMissingVideo,
    required this._deviceState,
    required this._photoPermission,
    required this._appVersion,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const minInterval = Duration(minutes: 15);

  final BackupCheckInApiRepository _repository;
  final StoreService _store;
  final Future<int> Function(String userId) _visibleWaiting;
  final Future<int> Function(String userId) _privateWaiting;
  final Future<int> Function(String userId) _visibleRefused;
  final Future<int> Function(String userId) _visibleMissingVideo;
  final Future<BackupDeviceState> Function() _deviceState;
  final Future<DevicePermissionStatus> Function() _photoPermission;
  final Future<String> Function() _appVersion;
  final DateTime Function() _now;
  final Logger _log = Logger('BackupCheckInService');

  Future<void> recordTimelineUpload() async {
    try {
      await _store.put(StoreKey.lastTimelineUploadAt, _now());
    } catch (error) {
      _log.warning('Could not record the last timeline upload', error);
    }
  }

  Future<void> checkIn(String userId) async {
    try {
      final now = _now();
      final last = _store.tryGet(StoreKey.lastBackupCheckInAt);
      if (last != null && now.difference(last) < minInterval) {
        return;
      }
      await _repository.checkIn(await _collect(userId));
      await _store.put(StoreKey.lastBackupCheckInAt, now);
    } catch (error) {
      _log.warning('Could not check in after the backup run', error);
    }
  }

  Future<BackupCheckIn> _collect(String userId) async {
    final device = await _deviceState();
    return BackupCheckIn(
      appVersion: await _appVersion(),
      lastUploadAt: _store.tryGet(StoreKey.lastTimelineUploadAt),
      waitingCount: await _visibleWaiting(userId),
      privateWaitingCount: await _privateWaiting(userId),
      refusedCount: await _visibleRefused(userId),
      missingVideoCount: await _visibleMissingVideo(userId),
      backgroundRefreshAvailable: device.backgroundRefreshAvailable,
      lowPowerMode: device.lowPowerMode,
      photoAccess: PhotoAccessLevel.fromPermission(await _photoPermission()),
    );
  }
}
