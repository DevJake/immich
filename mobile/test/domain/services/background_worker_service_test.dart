import 'dart:async';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/data/data_controller.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/backup/upload_byte_budget.model.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/services/background_worker.service.dart';
import 'package:immich_mobile/domain/services/backup_check_in.service.dart';
import 'package:immich_mobile/domain/services/hash.service.dart';
import 'package:immich_mobile/domain/services/local_sync.service.dart';
import 'package:immich_mobile/domain/services/sync_linked_album.service.dart';
import 'package:immich_mobile/domain/services/sync_stream.service.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/platform/background_worker_api.g.dart';
import 'package:immich_mobile/providers/backup/backup_check_in.provider.dart';
import 'package:immich_mobile/providers/infrastructure/sync.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:mocktail/mocktail.dart';

import '../../fixtures/user.stub.dart';
import '../../service.mocks.dart';

class MockDataController extends Mock implements DataController {}

class MockLocalSyncService extends Mock implements LocalSyncService {}

class MockSyncStreamService extends Mock implements SyncStreamService {}

class MockHashService extends Mock implements HashService {}

class MockSyncLinkedAlbumService extends Mock implements SyncLinkedAlbumService {}

class MockBackgroundWorkerBgHostApi extends Mock implements BackgroundWorkerBgHostApi {}

class MockBackupCheckInService extends Mock implements BackupCheckInService {}

void main() {
  late BackgroundWorkerBgService sut;
  late MockSyncStreamService mockRemoteSyncService;
  late MockLocalSyncService mockLocalSyncService;
  late MockHashService mockHashService;
  late MockBackgroundUploadService mockBackgroundUploadService;
  late MockForegroundUploadService mockForegroundUploadService;
  late MockSyncLinkedAlbumService mockSyncLinkedAlbumService;
  late MockBackgroundWorkerBgHostApi mockBackgroundHostApi;
  late MockBackupCheckInService mockCheckIns;
  late int albumSteps;
  late Drift db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    registerFallbackValue(Completer<void>());
    registerFallbackValue(const UploadCallbacks());

    db = Drift(drift.DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await SettingsRepository.ensureInitialized(db);
    await SettingsRepository.instance.write(SettingsKey.backupEnabled, true);
    await SettingsRepository.instance.write(SettingsKey.backupSyncAlbums, true);
  });

  tearDownAll(() async {
    debugDefaultTargetPlatformOverride = null;
    await db.close();
  });

  setUp(() {
    mockLocalSyncService = MockLocalSyncService();
    mockHashService = MockHashService();
    final mockUserService = MockUserService();
    mockRemoteSyncService = MockSyncStreamService();
    mockBackgroundUploadService = MockBackgroundUploadService();
    mockForegroundUploadService = MockForegroundUploadService();
    mockSyncLinkedAlbumService = MockSyncLinkedAlbumService();
    mockBackgroundHostApi = MockBackgroundWorkerBgHostApi();
    when(() => mockBackgroundHostApi.reportProgress(any(), any())).thenAnswer((_) async {});

    when(() => mockLocalSyncService.sync()).thenAnswer((_) async {});
    when(() => mockHashService.hashAssets()).thenAnswer((_) async {});
    when(() => mockUserService.tryGetMyUser()).thenReturn(UserStub.admin);
    when(() => mockUserService.watchMyUser()).thenAnswer((_) => const Stream.empty());
    when(() => mockBackgroundUploadService.getActiveTasks(kBackupGroup)).thenAnswer((_) async => []);
    when(
      () => mockBackgroundUploadService.startHandOff(
        any(),
        byteCeiling: any(named: 'byteCeiling'),
        onVisibleProgress: any(named: 'onVisibleProgress'),
      ),
    ).thenAnswer((_) async {});
    when(() => mockBackgroundUploadService.resume()).thenAnswer((_) async {});
    when(() => mockBackgroundUploadService.topUpHandOff()).thenAnswer((_) async {});
    when(() => mockBackgroundUploadService.whenSettled()).thenAnswer((_) async {});
    when(() => mockBackgroundUploadService.taskStatusStream).thenAnswer((_) => const Stream.empty());
    albumSteps = 0;
    mockCheckIns = MockBackupCheckInService();
    when(() => mockCheckIns.checkIn(any())).thenAnswer((_) async {});
    when(
      () => mockSyncLinkedAlbumService.syncLinkedAlbums(any(), cancellation: any(named: 'cancellation')),
    ).thenAnswer((_) async => albumSteps += 1);

    final dataController = MockDataController();
    when(() => dataController.db).thenReturn(db);
    sut = BackgroundWorkerBgService(
      dataController: dataController,
      apiService: MockApiService(),
      backgroundHostApi: mockBackgroundHostApi,
      overrides: [
        localSyncServiceProvider.overrideWithValue(mockLocalSyncService),
        syncStreamServiceProvider.overrideWithValue(mockRemoteSyncService),
        hashServiceProvider.overrideWithValue(mockHashService),
        currentUserProvider.overrideWith((ref) => CurrentUserProvider(mockUserService)),
        foregroundUploadServiceProvider.overrideWithValue(mockForegroundUploadService),
        backgroundUploadServiceProvider.overrideWithValue(mockBackgroundUploadService),
        syncLinkedAlbumServiceProvider.overrideWithValue(mockSyncLinkedAlbumService),
        backupCheckInServiceProvider.overrideWithValue(mockCheckIns),
      ],
    );
  });

  group('onAndroidUpload', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);
    });

    tearDown(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    void stubUploads(Future<void> Function(UploadCallbacks callbacks) uploads) {
      when(
        () => mockForegroundUploadService.uploadCandidates(
          any(),
          any(),
          callbacks: any(named: 'callbacks'),
          useSequentialUpload: true,
        ),
      ).thenAnswer((invocation) => uploads(invocation.namedArguments[#callbacks] as UploadCallbacks));
    }

    test('syncs again and adds the uploads to their albums when the run ends', () async {
      stubUploads((callbacks) async => callbacks.onSuccess?.call('local-1', 'remote-1'));

      await sut.onAndroidUpload(20);

      verify(() => mockRemoteSyncService.sync()).called(2);
      expect(albumSteps, 1);
    });

    test('check-in: an Android background run checks in when it ends', () async {
      stubUploads((_) async {});

      await sut.onAndroidUpload(20);

      verify(() => mockCheckIns.checkIn(UserStub.admin.id)).called(1);
    });

    test('adds earlier uploads to their albums when nothing was uploaded', () async {
      stubUploads((_) async {});

      await sut.onAndroidUpload(20);

      expect(albumSteps, 1);
    });

    test('adds the uploads to their albums every 10 uploads', () {
      fakeAsync((async) {
        stubUploads((callbacks) async {
          for (var i = 0; i < 10; i++) {
            callbacks.onSuccess?.call('local-$i', 'remote-$i');
          }
          await Future<void>.delayed(const Duration(minutes: 5));
        });

        unawaited(sut.onAndroidUpload(20));
        async.elapse(const Duration(seconds: 10));

        expect(albumSteps, 1);
      });
    });

    test('runs one album step at a time', () {
      fakeAsync((async) {
        final albumStep = Completer<void>();
        when(
          () => mockSyncLinkedAlbumService.syncLinkedAlbums(any(), cancellation: any(named: 'cancellation')),
        ).thenAnswer((_) {
          albumSteps += 1;
          return albumStep.future;
        });
        stubUploads((callbacks) async {
          for (var i = 0; i < 100; i++) {
            callbacks.onSuccess?.call('local-$i', 'remote-$i');
          }
        });

        unawaited(sut.onAndroidUpload(20));
        async.flushMicrotasks();
        expect(albumSteps, 1);

        albumStep.complete();
        async.flushMicrotasks();
        expect(albumSteps, 2);
      });
    });

    test('leaves the albums alone when the run times out', () {
      fakeAsync((async) {
        stubUploads((callbacks) async {
          callbacks.onSuccess?.call('local-1', 'remote-1');
          await Future<void>.delayed(const Duration(minutes: 20));
        });

        unawaited(sut.onAndroidUpload(20));
        async.elapse(const Duration(minutes: 21));

        expect(albumSteps, 0);
      });
    });
  });

  group('onIosUpload', () {
    test('lists a new batch only after the remote sync finished', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verifyNever(
        () => mockBackgroundUploadService.startHandOff(
          any(),
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      );

      remoteSync.complete(true);
      await upload;
      verify(
        () => mockBackgroundUploadService.startHandOff(
          UserStub.admin.id,
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).called(1);
    });

    test('does not list a new batch when the remote sync fails', () async {
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => false);

      await sut.onIosUpload(true, 20);

      verifyNever(
        () => mockBackgroundUploadService.startHandOff(
          any(),
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      );
    });

    test('does not list a new batch when the run times out before the remote sync finished', () {
      fakeAsync((async) {
        final remoteSync = Completer<bool>();
        when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);

        unawaited(sut.onIosUpload(true, 20));
        async.elapse(const Duration(seconds: 20));
        remoteSync.complete(true);
        async.flushMicrotasks();

        verifyNever(
          () => mockBackgroundUploadService.startHandOff(
            any(),
            byteCeiling: any(named: 'byteCeiling'),
            onVisibleProgress: any(named: 'onVisibleProgress'),
          ),
        );
      });
    });

    test('resumes pending uploads without waiting for the remote sync', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);
      when(
        () => mockBackgroundUploadService.getActiveTasks(kBackupGroup),
      ).thenAnswer((_) async => [UploadTask(url: 'https://example.com', filename: 'photo.jpg')]);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verify(() => mockBackgroundUploadService.resume()).called(1);

      remoteSync.complete(true);
      await upload;
    });

    test('check-in: an iOS background run checks in when it ends, not before', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verifyNever(() => mockCheckIns.checkIn(any()));

      remoteSync.complete(true);
      await upload;
      verify(() => mockCheckIns.checkIn(UserStub.admin.id)).called(1);
    });

    test('adds earlier uploads to their albums after the remote sync', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);
      when(
        () => mockBackgroundUploadService.getActiveTasks(kBackupGroup),
      ).thenAnswer((_) async => [UploadTask(url: 'https://example.com', filename: 'photo.jpg')]);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verify(() => mockRemoteSyncService.sync()).called(1);
      expect(albumSteps, 0);

      remoteSync.complete(true);
      await upload;
      expect(albumSteps, 1);
    });

    group('photos found by the scan of the same run', () {
      late Set<String> found;
      late Set<String> hashed;
      late Set<String> handedOff;

      setUp(() {
        found = {};
        hashed = {};
        handedOff = {};
        when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);
        when(() => mockLocalSyncService.sync()).thenAnswer((_) async {
          await Future<void>.delayed(const Duration(seconds: 1));
          found.add('new-photo');
        });
        when(() => mockHashService.hashAssets()).thenAnswer((_) async {
          final seen = Set.of(found);
          await Future<void>.delayed(const Duration(seconds: 1));
          hashed.addAll(seen);
        });
        when(
          () => mockBackgroundUploadService.startHandOff(
            any(),
            byteCeiling: any(named: 'byteCeiling'),
            onVisibleProgress: any(named: 'onVisibleProgress'),
          ),
        ).thenAnswer((_) async => handedOff.addAll(hashed));
        when(() => mockBackgroundUploadService.topUpHandOff()).thenAnswer((_) async => handedOff.addAll(hashed));
      });

      test('are handed off before the run ends', () {
        fakeAsync((async) {
          unawaited(sut.onIosUpload(true, 20));
          async.elapse(const Duration(seconds: 10));

          expect(handedOff, {'new-photo'});
        });
      });

      test('are handed off while a long hashing pass is still running', () {
        fakeAsync((async) {
          when(() => mockHashService.hashAssets()).thenAnswer((_) async {
            hashed.addAll(found);
            await Future<void>.delayed(const Duration(hours: 1));
          });

          unawaited(sut.onIosUpload(false, null));
          async.elapse(const Duration(minutes: 2));

          expect(handedOff, {'new-photo'});
          async.elapse(const Duration(hours: 1));
        });
      });
    });

    test('a refresh wake queues up to the refresh byte budget', () async {
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);

      await sut.onIosUpload(true, 20);

      verify(
        () => mockBackgroundUploadService.startHandOff(
          UserStub.admin.id,
          byteCeiling: UploadByteBudget.refreshCeiling,
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).called(1);
    });

    test('a processing wake queues up to the larger processing byte budget', () async {
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);

      await sut.onIosUpload(false, null);

      verify(
        () => mockBackgroundUploadService.startHandOff(
          UserStub.admin.id,
          byteCeiling: UploadByteBudget.processingCeiling,
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).called(1);
    });

    test('progress of visible uploads reaches the native task', () async {
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);
      when(
        () => mockBackgroundUploadService.startHandOff(
          any(),
          byteCeiling: any(named: 'byteCeiling'),
          onVisibleProgress: any(named: 'onVisibleProgress'),
        ),
      ).thenAnswer((invocation) async {
        final onProgress = invocation.namedArguments[#onVisibleProgress] as void Function(int, int);
        onProgress(1, 3);
      });

      await sut.onIosUpload(false, null);

      verify(() => mockBackgroundHostApi.reportProgress(1, 3)).called(1);
    });
  });
}
