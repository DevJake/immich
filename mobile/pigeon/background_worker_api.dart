import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/background_worker_api.g.dart',
    swiftOut: 'ios/Runner/Background/BackgroundWorker.g.swift',
    swiftOptions: SwiftOptions(includeErrorClass: false),
    kotlinOut: 'android/app/src/main/kotlin/app/alextran/immich/background/BackgroundWorker.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.alextran.immich.background'),
    dartOptions: DartOptions(),
    dartPackageName: 'immich_mobile',
  ),
)
class BackgroundWorkerSettings {
  final bool requiresCharging;
  final int minimumDelaySeconds;

  const BackgroundWorkerSettings({required this.requiresCharging, required this.minimumDelaySeconds});
}

class BackupDeviceConditions {
  final bool backgroundRefreshAvailable;
  final bool lowPowerMode;

  const BackupDeviceConditions({required this.backgroundRefreshAvailable, required this.lowPowerMode});
}

@HostApi()
abstract class BackgroundWorkerFgHostApi {
  void enable();

  void saveNotificationMessage(String title, String body);

  void configure(BackgroundWorkerSettings settings);

  void disable();

  bool wasLaunchedInBackground();

  bool canBackUpNow();

  void backUpNow();

  int? freeTempBytes();

  bool claimForegroundBackup();

  void releaseForegroundBackup();

  BackupDeviceConditions backupDeviceConditions();
}

@HostApi()
abstract class BackgroundWorkerBgHostApi {
  void onInitialized();

  void reportProgress(int completed, int total);

  void close();
}

@FlutterApi()
abstract class BackgroundWorkerFlutterApi {
  @async
  void onIosUpload(bool isRefresh, int? maxSeconds);

  @async
  bool onAndroidUpload(int? maxMinutes);

  @async
  void cancel();
}
