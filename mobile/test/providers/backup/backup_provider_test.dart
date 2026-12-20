import 'dart:async';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';
import 'package:mocktail/mocktail.dart';

class MockForegroundUploadService extends Mock implements ForegroundUploadService {}

class MockBackgroundUploadService extends Mock implements BackgroundUploadService {}

void main() {
  late MockForegroundUploadService foregroundUploadService;
  late MockBackgroundUploadService backgroundUploadService;
  late BackupNotifier notifier;

  setUpAll(() {
    registerFallbackValue(Completer<void>());
    registerFallbackValue(const UploadCallbacks());
  });

  setUp(() {
    foregroundUploadService = MockForegroundUploadService();
    backgroundUploadService = MockBackgroundUploadService();
    notifier = BackupNotifier(
      foregroundUploadService,
      backgroundUploadService,
      UploadSpeedManager(),
      isPrivateUpload: (_) => SynchronousFuture(false),
    );
    addTearDown(() {
      if (notifier.mounted) {
        notifier.dispose();
      }
    });
  });

  void mockCounts({required int total, required int remainder, int processing = 0}) {
    when(
      () => foregroundUploadService.getBackupCounts('user-1'),
    ).thenAnswer((_) async => (total: total, remainder: remainder, processing: processing));
  }

  Future<void Function(String, String)> startAndCaptureOnSuccess() async {
    void Function(String, String)? onSuccess;
    when(() => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks'))).thenAnswer((
      invocation,
    ) async {
      onSuccess = (invocation.namedArguments[#callbacks] as UploadCallbacks).onSuccess;
    });
    await notifier.startForegroundBackup('user-1');
    return onSuccess!;
  }

  group('foreground backup counts', () {
    test('successes move one asset from remainder to backup', () async {
      mockCounts(total: 25, remainder: 25);
      final onSuccess = await startAndCaptureOnSuccess();

      for (var i = 0; i < 10; i++) {
        onSuccess('asset-$i', 'remote-$i');
      }

      expect(notifier.state.remainderCount, 15);
      expect(notifier.state.backupCount, 10);
      expect(notifier.state.backupCount + notifier.state.remainderCount, notifier.state.totalCount);
    });

    test('a duplicate success after pause and resume cannot go below zero', () async {
      mockCounts(total: 1, remainder: 1);

      final firstRun = await startAndCaptureOnSuccess();
      expect(notifier.state.remainderCount, 1);
      firstRun('asset-1', 'remote-1');
      expect(notifier.state.remainderCount, 0);

      notifier.stopForegroundBackup(reason: "test");

      final resumedRun = await startAndCaptureOnSuccess();
      expect(notifier.state.remainderCount, 1);
      verify(() => foregroundUploadService.getBackupCounts('user-1')).called(2);

      resumedRun('asset-1', 'remote-1');
      expect(notifier.state.remainderCount, 0);
      expect(notifier.state.backupCount, 1);
    });

    test('a drifted counter state heals at run start', () async {
      mockCounts(total: 91, remainder: 7);
      notifier.state = notifier.state.copyWith(totalCount: 91, backupCount: 103, remainderCount: -12);

      await startAndCaptureOnSuccess();

      expect(notifier.state.totalCount, 91);
      expect(notifier.state.remainderCount, 7);
      expect(notifier.state.backupCount, 84);
    });

    test('on iOS the foreground keeps the background queue topped up instead of cancelling it', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      mockCounts(total: 1, remainder: 1);
      when(() => backgroundUploadService.startHandOff('user-1')).thenAnswer((_) async {});
      when(
        () => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks')),
      ).thenAnswer((_) async {});

      await notifier.startForegroundBackup('user-1');

      verify(() => backgroundUploadService.startHandOff('user-1')).called(1);
      verifyNever(() => backgroundUploadService.cancel());
      verify(
        () => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks')),
      ).called(1);
    });

    test('leaving the foreground stops topping up but keeps the queued uploads', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      mockCounts(total: 1, remainder: 1);
      when(() => backgroundUploadService.startHandOff('user-1')).thenAnswer((_) async {});
      await startAndCaptureOnSuccess();

      notifier.stopForegroundBackup(reason: 'test');

      verify(() => backgroundUploadService.stopHandOff()).called(1);
      verifyNever(() => backgroundUploadService.cancel());
    });

    test('a late success after dispose does not throw', () async {
      mockCounts(total: 2, remainder: 2);
      final onSuccess = await startAndCaptureOnSuccess();
      notifier.dispose();

      onSuccess('asset-1', 'remote-1');
    });
  });

  group('background wake', () {
    test('tops up the queue within the byte budget even while uploads are still pending', () async {
      final task = UploadTask(taskId: 'queued', url: 'http://server/assets', filename: 'a.jpg');
      when(() => backgroundUploadService.getActiveTasks(any())).thenAnswer((_) async => [task]);
      when(() => backgroundUploadService.resume()).thenAnswer((_) async {});
      when(
        () => backgroundUploadService.uploadBackupCandidates(
          'user-1',
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).thenAnswer((_) async {});

      await notifier.startBackupWithURLSession('user-1', Future.value(true), byteCeiling: 42);

      verify(() => backgroundUploadService.resume()).called(1);
      verify(
        () => backgroundUploadService.uploadBackupCandidates(
          'user-1',
          byteCeiling: 42,
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).called(1);
    });

    test('queues nothing new when the remote sync failed', () async {
      when(() => backgroundUploadService.getActiveTasks(any())).thenAnswer((_) async => []);

      await notifier.startBackupWithURLSession('user-1', Future.value(false));

      verifyNever(
        () => backgroundUploadService.uploadBackupCandidates(
          any(),
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      );
    });
  });
}
