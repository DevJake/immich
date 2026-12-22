import 'dart:async';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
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

  test('check-in: a foreground backup run checks in when it ends, even when it fails', () async {
    final checkedIn = <String>[];
    notifier.dispose();
    notifier = BackupNotifier(
      foregroundUploadService,
      backgroundUploadService,
      UploadSpeedManager(),
      isPrivateUpload: (_) => SynchronousFuture(false),
      checkIn: (userId) async => checkedIn.add(userId),
    );
    mockCounts(total: 1, remainder: 1);
    final upload = Completer<void>();
    when(
      () => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks')),
    ).thenAnswer((_) => upload.future);

    final run = notifier.startForegroundBackup('user-1');
    await pumpEventQueue();
    expect(checkedIn, isEmpty);

    upload.completeError(Exception('server down'));
    await expectLater(run, throwsException);
    expect(checkedIn, ['user-1']);
  });

  group('continuing a foreground backup', () {
    late List<Completer<void>> passes;
    late List<Completer<void>> tokens;

    setUp(() {
      passes = [];
      tokens = [];
      mockCounts(total: 2, remainder: 2);
      when(() => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks'))).thenAnswer(
        (invocation) {
          tokens.add(invocation.positionalArguments[1] as Completer<void>);
          passes.add(Completer<void>());
          return passes.last.future;
        },
      );
    });

    test('never interrupts uploads in progress, and runs again after them', () async {
      unawaited(notifier.startForegroundBackup('user-1'));
      await pumpEventQueue();

      unawaited(notifier.continueForegroundBackup('user-1'));
      await pumpEventQueue();
      expect(passes, hasLength(1));
      expect(tokens.single.isCompleted, isFalse);

      passes.first.complete();
      await pumpEventQueue();
      expect(passes, hasLength(2));

      passes.last.complete();
      await pumpEventQueue();
      expect(passes, hasLength(2));
    });

    test('runs another pass once the last one ended', () async {
      unawaited(notifier.startForegroundBackup('user-1'));
      await pumpEventQueue();
      passes.first.complete();
      await pumpEventQueue();

      unawaited(notifier.continueForegroundBackup('user-1'));
      await pumpEventQueue();

      expect(passes, hasLength(2));
    });

    test('a failed pass does not block the next one', () async {
      final failed = notifier.startForegroundBackup('user-1');
      await pumpEventQueue();
      passes.first.completeError(StateError('server down'));
      await expectLater(failed, throwsStateError);

      unawaited(notifier.continueForegroundBackup('user-1'));
      await pumpEventQueue();

      expect(passes, hasLength(2));
    });
  });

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
    test('keeps the queue topped up within the byte budget until its uploads settle', () async {
      final task = UploadTask(taskId: 'queued', url: 'http://server/assets', filename: 'a.jpg');
      when(() => backgroundUploadService.getActiveTasks(any())).thenAnswer((_) async => [task]);
      when(() => backgroundUploadService.resume()).thenAnswer((_) async {});
      when(
        () => backgroundUploadService.startHandOff(
          'user-1',
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).thenAnswer((_) async {});
      final settled = Completer<void>();
      when(() => backgroundUploadService.whenSettled()).thenAnswer((_) => settled.future);

      var finished = false;
      unawaited(
        notifier
            .startBackupWithURLSession('user-1', Future.value(true), byteCeiling: 42, until: Completer<void>().future)
            .then((_) => finished = true),
      );
      await pumpEventQueue();

      verify(() => backgroundUploadService.resume()).called(1);
      verify(
        () => backgroundUploadService.startHandOff(
          'user-1',
          byteCeiling: 42,
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).called(1);
      expect(finished, isFalse);

      settled.complete();
      await pumpEventQueue();
      expect(finished, isTrue);
    });

    test('stops waiting for uploads once the wake runs out of time', () async {
      when(() => backgroundUploadService.getActiveTasks(any())).thenAnswer((_) async => []);
      when(
        () => backgroundUploadService.startHandOff(
          'user-1',
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).thenAnswer((_) async {});
      when(() => backgroundUploadService.whenSettled()).thenAnswer((_) => Completer<void>().future);

      await notifier.startBackupWithURLSession('user-1', Future.value(true), until: Future.value());
    });

    test('queues nothing new when the remote sync failed', () async {
      when(() => backgroundUploadService.getActiveTasks(any())).thenAnswer((_) async => []);

      await notifier.startBackupWithURLSession('user-1', Future.value(false));

      verifyNever(
        () => backgroundUploadService.startHandOff(
          any(),
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      );
    });
  });

  group('handed-off uploads', () {
    late StreamController<TaskStatusUpdate> statuses;

    setUp(() {
      statuses = StreamController<TaskStatusUpdate>.broadcast();
      addTearDown(statuses.close);
      notifier.dispose();
      notifier = BackupNotifier(
        foregroundUploadService,
        backgroundUploadService,
        UploadSpeedManager(),
        isPrivateUpload: (localAssetId) => SynchronousFuture(localAssetId == 'private'),
        handedOffUploads: statuses.stream,
      );
      mockCounts(total: 5, remainder: 5);
    });

    UploadTask task(
      String id, {
      UploadVisibility visibility = UploadVisibility.timeline,
      bool livePhotoMotion = false,
    }) => UploadTask(
      taskId: id,
      url: 'http://server/assets',
      filename: '$id.jpg',
      metaData: UploadTaskMetadata(
        localAssetId: id,
        isLivePhotos: livePhotoMotion,
        livePhotoVideoId: '',
        uploadVisibility: visibility,
      ).toJson(),
    );

    test('counts: a finished background upload of a timeline asset moves it from remainder to backup', () async {
      await notifier.getBackupStatus('user-1');

      statuses.add(TaskStatusUpdate(task('done'), TaskStatus.complete));
      statuses.add(TaskStatusUpdate(task('failed'), TaskStatus.failed));
      statuses.add(TaskStatusUpdate(task('live', livePhotoMotion: true), TaskStatus.complete));
      await pumpEventQueue();

      expect(notifier.state.backupCount, 1);
      expect(notifier.state.remainderCount, 4);
    });

    test('counts: finished background uploads of locked, safety-net or private assets are never counted', () async {
      await notifier.getBackupStatus('user-1');

      statuses.add(TaskStatusUpdate(task('locked', visibility: UploadVisibility.locked), TaskStatus.complete));
      statuses.add(TaskStatusUpdate(task('net', visibility: UploadVisibility.safetyNet), TaskStatus.complete));
      statuses.add(TaskStatusUpdate(task('private'), TaskStatus.complete));
      await pumpEventQueue();

      expect(notifier.state.backupCount, 0);
      expect(notifier.state.remainderCount, 5);
    });
  });

  group('backup ownership', () {
    test('on iOS the app does not back up while a background run owns the backup', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      notifier.dispose();
      notifier = BackupNotifier(
        foregroundUploadService,
        backgroundUploadService,
        UploadSpeedManager(),
        isPrivateUpload: (_) => SynchronousFuture(false),
        claimForegroundBackup: () async => false,
      );
      mockCounts(total: 1, remainder: 1);

      await notifier.startForegroundBackup('user-1');

      verifyNever(() => backgroundUploadService.startHandOff(any()));
      verifyNever(() => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks')));
    });

    test('on iOS stopping the app backup hands ownership back for background runs', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var owned = false;
      notifier.dispose();
      notifier = BackupNotifier(
        foregroundUploadService,
        backgroundUploadService,
        UploadSpeedManager(),
        isPrivateUpload: (_) => SynchronousFuture(false),
        claimForegroundBackup: () async => owned = true,
        releaseForegroundBackup: () async => owned = false,
      );
      mockCounts(total: 1, remainder: 1);
      when(() => backgroundUploadService.startHandOff('user-1')).thenAnswer((_) async {});
      await startAndCaptureOnSuccess();
      expect(owned, isTrue);

      notifier.stopForegroundBackup(reason: 'test');
      await pumpEventQueue();

      expect(owned, isFalse);
    });
  });
}
