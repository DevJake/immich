import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/pages/backup/upload_detail.page.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';
import 'package:mocktail/mocktail.dart';

import '../../widget_tester_extensions.dart';

class _MockForegroundUploadService extends Mock implements ForegroundUploadService {}

class _MockBackgroundUploadService extends Mock implements BackgroundUploadService {}

const _hiddenId = 'hidden-asset';
const _safetyNetId = 'safety-net-asset';
const _normalId = 'normal-asset';
const _privateIds = {_hiddenId, _safetyNetId};

void main() {
  late _MockForegroundUploadService foregroundUploadService;
  late BackupNotifier notifier;
  late UploadCallbacks callbacks;

  setUpAll(() {
    registerFallbackValue(Completer<void>());
    registerFallbackValue(const UploadCallbacks());
  });

  setUp(() {
    foregroundUploadService = _MockForegroundUploadService();
    when(
      () => foregroundUploadService.getBackupCounts(any()),
    ).thenAnswer((_) async => (total: 5, remainder: 5, processing: 0));
    when(() => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks'))).thenAnswer((
      invocation,
    ) async {
      callbacks = invocation.namedArguments[#callbacks] as UploadCallbacks;
    });
    notifier = BackupNotifier(
      foregroundUploadService,
      _MockBackgroundUploadService(),
      UploadSpeedManager(),
      isPrivateUpload: (localAssetId) async => _privateIds.contains(localAssetId),
    );
  });

  Future<void> pumpUploadDetail(WidgetTester tester) async {
    await tester.pumpConsumerWidget(
      const UploadDetailPage(),
      overrides: [backupProvider.overrideWith((ref) => notifier)],
    );
    await tester.runAsync(() => notifier.startForegroundBackup('user-1'));
    await tester.pumpAndSettle();
  }

  Future<void> uploadHalfway(WidgetTester tester, String localAssetId, String filename) async {
    callbacks.onProgress!(localAssetId, filename, 50, 100);
    await tester.pumpAndSettle();
    callbacks.onProgress!(localAssetId, filename, 60, 100);
    await tester.pumpAndSettle();
  }

  Future<void> finishUpload(WidgetTester tester, String localAssetId) async {
    callbacks.onSuccess!(localAssetId, 'remote-$localAssetId');
    await tester.pumpAndSettle();
  }

  void expectCountsUnchanged() {
    expect(notifier.state.totalCount, 5);
    expect(notifier.state.remainderCount, 5);
    expect(notifier.state.backupCount, 0);
  }

  testWidgets('a hidden upload produces no row and leaves the counts unchanged', (tester) async {
    await pumpUploadDetail(tester);

    await uploadHalfway(tester, _hiddenId, 'IMG_HIDDEN.HEIC');

    expect(find.textContaining('IMG_HIDDEN'), findsNothing);
    expect(find.text('60%'), findsNothing);
    expect(notifier.state.uploadItems, isEmpty);

    await finishUpload(tester, _hiddenId);
    expectCountsUnchanged();
  });

  testWidgets('a safety-net upload produces no row and leaves the counts unchanged', (tester) async {
    await pumpUploadDetail(tester);

    await uploadHalfway(tester, _safetyNetId, 'IMG_BURST.HEIC');
    callbacks.onError!(_safetyNetId, 'IMG_BURST.HEIC failed');
    await tester.pumpAndSettle();

    expect(find.textContaining('IMG_BURST'), findsNothing);
    expect(find.text('60%'), findsNothing);
    expect(notifier.state.uploadItems, isEmpty);
    expect(notifier.state.errorCount, 0);

    await finishUpload(tester, _safetyNetId);
    expectCountsUnchanged();
  });

  testWidgets('a private iCloud download shows no card', (tester) async {
    await pumpUploadDetail(tester);

    callbacks.onICloudProgress!(_hiddenId, 0.4);
    await tester.pumpAndSettle();
    callbacks.onICloudProgress!(_safetyNetId, 0.4);
    await tester.pumpAndSettle();

    expect(find.text(_hiddenId), findsNothing);
    expect(find.text(_safetyNetId), findsNothing);
    expect(find.byIcon(Icons.cloud_download_rounded), findsNothing);
    expect(notifier.state.iCloudDownloadProgress, isEmpty);
  });

  testWidgets('a normal upload shows a row and is counted', (tester) async {
    await pumpUploadDetail(tester);

    await uploadHalfway(tester, _normalId, 'IMG_0001.HEIC');

    expect(find.text('IMG_0001.HEIC'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);

    await finishUpload(tester, _normalId);
    expect(notifier.state.backupCount, 1);
    expect(notifier.state.remainderCount, 4);
    await tester.pump(const Duration(seconds: 2));
  });
}
