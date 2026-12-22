import 'package:immich_mobile/constants/enums.dart';

enum PhotoAccessLevel {
  full,
  limited,
  denied;

  static PhotoAccessLevel fromPermission(DevicePermissionStatus status) => switch (status) {
    DevicePermissionStatus.granted => full,
    DevicePermissionStatus.limited => limited,
    DevicePermissionStatus.denied || DevicePermissionStatus.permanentlyDenied => denied,
  };
}

typedef BackupDeviceState = ({bool backgroundRefreshAvailable, bool lowPowerMode});

class BackupCheckIn {
  const BackupCheckIn({
    required this.appVersion,
    required this.lastUploadAt,
    required this.waitingCount,
    this.privateWaitingCount = 0,
    this.refusedCount = 0,
    this.missingVideoCount = 0,
    required this.backgroundRefreshAvailable,
    required this.lowPowerMode,
    required this.photoAccess,
  });

  final String appVersion;
  final DateTime? lastUploadAt;
  final int waitingCount;
  final int privateWaitingCount;
  final int refusedCount;
  final int missingVideoCount;
  final bool backgroundRefreshAvailable;
  final bool lowPowerMode;
  final PhotoAccessLevel photoAccess;
}
