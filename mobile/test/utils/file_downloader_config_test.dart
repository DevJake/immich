import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/utils/file_downloader_config.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('on iOS every queued upload goes straight to URLSession instead of waiting in the app', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    expect(fileDownloaderGlobalConfig(), contains((Config.holdingQueue, false)));
  });

  test('on Android the holding queue still limits concurrent transfers', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    expect(fileDownloaderGlobalConfig(), contains((Config.holdingQueue, (6, 6, 3))));
  });
}
