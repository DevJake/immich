import 'package:background_downloader/background_downloader.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';

List<(String, Object)> fileDownloaderGlobalConfig() => [
  (Config.holdingQueue, CurrentPlatform.isIOS ? false : (6, 6, 3)),
  (Config.runInForegroundIfFileLargerThan, 256),
];
