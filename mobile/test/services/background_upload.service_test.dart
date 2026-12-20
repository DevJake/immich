import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/asset/device_asset_files.model.dart';
import 'package:immich_mobile/domain/models/backup/backup_candidate.model.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/repositories/upload_failure_report_api.repository.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:mocktail/mocktail.dart';

import '../fixtures/asset.stub.dart';
import '../infrastructure/repository.mock.dart';
import '../mocks/asset_entity.mock.dart';
import '../repository.mocks.dart';
import '../service.mocks.dart';

class MockUploadFailureReportApiRepository extends Mock implements UploadFailureReportApiRepository {}

void main() {
  late BackgroundUploadService sut;
  late MockUploadRepository mockUploadRepository;
  late MockStorageRepository mockStorageRepository;
  late MockLocalAssetRepository mockLocalAssetRepository;
  late MockBackupRepository mockBackupRepository;
  late MockAssetMediaRepository mockAssetMediaRepository;
  late MockAssetService mockAssetService;
  late Drift db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => 'test',
    );
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db));
    await SettingsRepository.ensureInitialized(db);

    await Store.put(StoreKey.serverEndpoint, 'http://test-server.com');
    registerFallbackValue(LocalAssetStub.image1);
    registerFallbackValue(<UploadTask>[]);
    registerFallbackValue(const PrivateUploadFailureCounts(locked: 0, safetyNet: 0, reasons: {}));
  });

  setUp(() {
    mockUploadRepository = MockUploadRepository();
    mockStorageRepository = MockStorageRepository();
    mockLocalAssetRepository = MockLocalAssetRepository();
    mockBackupRepository = MockBackupRepository();
    mockAssetMediaRepository = MockAssetMediaRepository();
    mockAssetService = MockAssetService();
    when(() => mockAssetService.stackEditedUpload(any(), any(), any())).thenAnswer((_) async {});
    when(() => mockBackupRepository.markIfUnsupported(any(), any())).thenAnswer((_) async => false);

    sut = BackgroundUploadService(
      mockUploadRepository,
      mockStorageRepository,
      mockLocalAssetRepository,
      mockBackupRepository,
      mockAssetMediaRepository,
      mockAssetService,
    );

    mockUploadRepository.onUploadStatus = (_) {};
    mockUploadRepository.onTaskProgress = (_) {};
  });

  tearDown(() {
    sut.dispose();
  });

  group('getUploadTask', () {
    test('should call getOriginalFilename from AssetMediaRepository for regular photo', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/file.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'OriginalPhoto.jpg');

      final task = await sut.getUploadTask(asset);

      expect(task, isNotNull);
      expect(task!.fields['filename'], equals('OriginalPhoto.jpg'));
      verify(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).called(1);
    });

    test('should call getOriginalFilename when original filename is null', () async {
      final asset = LocalAssetStub.image2;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/file.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => null);

      final task = await sut.getUploadTask(asset);

      expect(task, isNotNull);
      expect(task!.fields['filename'], equals(asset.name));
      verify(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).called(1);
    });

    test('should call getOriginalFilename for live photo', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/file.mov');

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => mockFile);
      when(
        () => mockAssetMediaRepository.getOriginalFilename(asset.id),
      ).thenAnswer((_) async => 'OriginalLivePhoto.HEIC');

      final task = await sut.getUploadTask(asset);
      expect(task, isNotNull);
      // For live photos, extension should be changed to match the video file
      expect(task!.fields['filename'], equals('OriginalLivePhoto.mov'));
      expect(task.fields['visibility'], equals('hidden'));
      verify(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).called(1);
    });

    test('should not set visibility for a regular photo', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/file.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'Regular.jpg');

      final task = await sut.getUploadTask(asset);
      expect(task, isNotNull);
      expect(task!.fields.containsKey('visibility'), isFalse);
    });

    test('corrects the extension when iOS returns a rendered file for a .dng asset', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/IMG_6499.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'IMG_6499.dng');

      final task = await sut.getUploadTask(asset);
      expect(task, isNotNull);
      expect(task!.fields['filename'], equals('IMG_6499.jpg'));
    });

    test('keeps the .dng extension for a genuine RAW original', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/IMG_5210.dng');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'IMG_5210.dng');

      final task = await sut.getUploadTask(asset);
      expect(task, isNotNull);
      expect(task!.fields['filename'], equals('IMG_5210.dng'));
    });

    test('borrows the extension from the asset name for an extensionless name (DJI/Fusion)', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/DJI_0001');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'DJI_0001');

      final task = await sut.getUploadTask(asset);
      expect(task, isNotNull);
      expect(task!.fields['filename'], equals('DJI_0001.jpg'));
    });

    test('builds no task for an extension the server does not accept, and checks a live photo by its video', () async {
      final photo = LocalAssetStub.image1;
      final livePhoto = LocalAssetStub.image2;
      final photoEntity = MockAssetEntity();
      final liveEntity = MockAssetEntity();

      when(() => photoEntity.isLivePhoto).thenReturn(false);
      when(() => liveEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(photo)).thenAnswer((_) async => photoEntity);
      when(() => mockStorageRepository.getAssetEntityForAsset(livePhoto)).thenAnswer((_) async => liveEntity);
      when(() => mockStorageRepository.getFileForAsset(photo.id)).thenAnswer((_) async => File('/path/AAAAA.djvu'));
      when(
        () => mockStorageRepository.getMotionFileForAsset(livePhoto),
      ).thenAnswer((_) async => File('/path/IMG_0001.mov'));
      when(() => mockAssetMediaRepository.getOriginalFilename(photo.id)).thenAnswer((_) async => 'AAAAA');
      when(() => mockAssetMediaRepository.getOriginalFilename(livePhoto.id)).thenAnswer((_) async => 'IMG_0001.HEIC');
      when(() => mockBackupRepository.markIfUnsupported(photo.id, '.djvu')).thenAnswer((_) async => true);

      expect(await sut.getUploadTask(photo), isNull);
      expect(await sut.getUploadTask(livePhoto), isNotNull);
      verify(() => mockBackupRepository.markIfUnsupported(livePhoto.id, '.mov')).called(1);
    });
  });

  group('getLivePhotoUploadTask', () {
    test('should call getOriginalFilename for live photo upload task', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/livephoto.heic');

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(
        () => mockAssetMediaRepository.getOriginalFilename(asset.id),
      ).thenAnswer((_) async => 'OriginalLivePhoto.HEIC');

      final task = await sut.getLivePhotoUploadTask(asset, 'video-id-123');

      expect(task, isNotNull);
      expect(task!.fields['filename'], equals('OriginalLivePhoto.HEIC'));
      expect(task.fields['livePhotoVideoId'], equals('video-id-123'));
      expect(task.fields.containsKey('visibility'), isFalse);
      verify(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).called(1);
    });

    test('should call getOriginalFilename when original filename is null', () async {
      final asset = LocalAssetStub.image2;
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/fallback.heic');

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => null);

      final task = await sut.getLivePhotoUploadTask(asset, 'video-id-456');
      expect(task, isNotNull);
      // Should fall back to asset.name when original filename is null
      expect(task!.fields['filename'], equals(asset.name));
      verify(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).called(1);
    });
  });

  group('Server Info - cloudId and eTag metadata', () {
    test('should include cloudId and eTag metadata on iOS when server version is 2.4+', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final sutWithV24 = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
      );
      addTearDown(() => sutWithV24.dispose());

      final assetWithCloudId = LocalAsset(
        id: 'test-asset-id',
        name: 'test.jpg',
        type: AssetType.image,
        createdAt: DateTime(2025, 1, 1),
        updatedAt: DateTime(2025, 1, 2),
        cloudId: 'cloud-id-123',
        latitude: 37.7749,
        longitude: -122.4194,
        adjustmentTime: DateTime(2026, 1, 2),
        playbackStyle: AssetPlaybackStyle.image,
        isEdited: false,
      );

      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/test.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(assetWithCloudId)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(assetWithCloudId.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(assetWithCloudId.id)).thenAnswer((_) async => 'test.jpg');

      final task = await sutWithV24.getUploadTask(assetWithCloudId);

      expect(task, isNotNull);
      expect(task!.fields.containsKey('metadata'), isTrue);

      final metadata = jsonDecode(task.fields['metadata']!) as List;
      expect(metadata, hasLength(1));
      expect(metadata[0]['key'], equals('mobile-app'));
      expect(metadata[0]['value']['iCloudId'], equals('cloud-id-123'));
      expect(metadata[0]['value']['createdAt'], isNotNull);
      expect(metadata[0]['value']['adjustmentTime'], isNotNull);
      expect(metadata[0]['value']['latitude'], isNotNull);
      expect(metadata[0]['value']['longitude'], isNotNull);
    });

    test('should NOT include metadata on Android regardless of server version', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final sutAndroid = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
      );
      addTearDown(() => sutAndroid.dispose());

      final assetWithCloudId = LocalAsset(
        id: 'test-asset-id',
        name: 'test.jpg',
        type: AssetType.image,
        createdAt: DateTime(2025, 1, 1),
        updatedAt: DateTime(2025, 1, 2),
        cloudId: 'cloud-id-123',
        latitude: 37.7749,
        longitude: -122.4194,
        playbackStyle: AssetPlaybackStyle.image,
        isEdited: false,
      );

      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/test.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(assetWithCloudId)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(assetWithCloudId.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(assetWithCloudId.id)).thenAnswer((_) async => 'test.jpg');

      final task = await sutAndroid.getUploadTask(assetWithCloudId);

      expect(task, isNotNull);
      expect(task!.fields.containsKey('metadata'), isFalse);
    });

    test('should NOT include metadata when cloudId is null even on iOS with server 2.4+', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final sutWithV24 = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
      );
      addTearDown(() => sutWithV24.dispose());

      final assetWithoutCloudId = LocalAsset(
        id: 'test-asset-id',
        name: 'test.jpg',
        type: AssetType.image,
        createdAt: DateTime(2025, 1, 1),
        updatedAt: DateTime(2025, 1, 2),
        cloudId: null, // No cloudId
        playbackStyle: AssetPlaybackStyle.image,
        isEdited: false,
      );

      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/test.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(assetWithoutCloudId)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(assetWithoutCloudId.id)).thenAnswer((_) async => mockFile);
      when(
        () => mockAssetMediaRepository.getOriginalFilename(assetWithoutCloudId.id),
      ).thenAnswer((_) async => 'test.jpg');

      final task = await sutWithV24.getUploadTask(assetWithoutCloudId);

      expect(task, isNotNull);
      expect(task!.fields.containsKey('metadata'), isFalse);
    });

    test('should include metadata for live photos with cloudId on iOS 2.4+', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final sutWithV24 = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
      );
      addTearDown(() => sutWithV24.dispose());

      final assetWithCloudId = LocalAsset(
        id: 'test-livephoto-id',
        name: 'livephoto.heic',
        type: AssetType.image,
        createdAt: DateTime(2025, 1, 1),
        updatedAt: DateTime(2025, 1, 2),
        cloudId: 'cloud-id-livephoto',
        latitude: 37.7749,
        longitude: -122.4194,
        playbackStyle: AssetPlaybackStyle.image,
        isEdited: false,
      );

      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/livephoto.heic');

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(assetWithCloudId)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(assetWithCloudId.id)).thenAnswer((_) async => mockFile);
      when(
        () => mockAssetMediaRepository.getOriginalFilename(assetWithCloudId.id),
      ).thenAnswer((_) async => 'livephoto.heic');

      final task = await sutWithV24.getLivePhotoUploadTask(assetWithCloudId, 'video-123');

      expect(task, isNotNull);
      expect(task!.fields.containsKey('metadata'), isTrue);
      expect(task.fields['livePhotoVideoId'], equals('video-123'));
      expect(task.fields.containsKey('visibility'), isFalse);

      final metadata = jsonDecode(task.fields['metadata']!) as List;
      expect(metadata, hasLength(1));
      expect(metadata[0]['key'], equals('mobile-app'));
      expect(metadata[0]['value']['iCloudId'], equals('cloud-id-livephoto'));
    });
  });

  group('onUploadStatus', () {
    test('stacks a plain photo after its upload', () async {
      final asset = LocalAssetStub.image1.copyWith(checksum: 'sha');
      final mockEntity = MockAssetEntity();
      final mockFile = File('/path/to/photo.jpg');
      final void Function(TaskStatusUpdate) onStatus = verify(
        () => mockUploadRepository.onUploadStatus = captureAny(),
      ).captured.first;

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => mockFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'photo.jpg');

      final task = await sut.getUploadTask(asset);
      onStatus(TaskStatusUpdate(task!, TaskStatus.complete, null, '{"id": "remote"}'));

      verify(() => mockAssetService.stackEditedUpload(asset.id, 'remote', 'sha')).called(1);
      verifyNoMoreInteractions(mockAssetService);
    });

    test('stacks the still of a live photo, not its video', () async {
      final asset = LocalAssetStub.image1.copyWith(checksum: 'sha');
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/still.heic');
      final videoFile = File('/path/to/motion.mov');
      final void Function(TaskStatusUpdate) onStatus = verify(
        () => mockUploadRepository.onUploadStatus = captureAny(),
      ).captured.first;

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => videoFile);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'live.heic');
      when(() => mockLocalAssetRepository.getById(asset.id)).thenAnswer((_) async => null);

      final video = await sut.getUploadTask(asset);
      final still = await sut.getLivePhotoUploadTask(asset, 'video');
      onStatus(TaskStatusUpdate(video!, TaskStatus.complete, null, '{"id": "video"}'));
      onStatus(TaskStatusUpdate(still!, TaskStatus.complete, null, '{"id": "still"}'));

      verify(() => mockAssetService.stackEditedUpload(asset.id, 'still', 'sha')).called(1);
      verifyNoMoreInteractions(mockAssetService);
    });
  });

  group('cancel', () {
    test('also cancels the live photo still group', () async {
      when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
      when(() => mockUploadRepository.reset(any())).thenAnswer((_) async => 0);
      when(() => mockUploadRepository.deleteDatabaseRecords(any())).thenAnswer((_) async {});
      when(() => mockUploadRepository.getActiveTasks(any())).thenAnswer((_) async => []);

      await sut.cancel();

      verify(() => mockUploadRepository.reset(kBackupLivePhotoGroup)).called(1);
      verify(() => mockUploadRepository.deleteDatabaseRecords(kBackupLivePhotoGroup)).called(1);
    });
  });

  LocalAsset photo(String id, DateTime createdAt) => LocalAsset(
    id: id,
    name: '$id.jpg',
    type: AssetType.image,
    createdAt: createdAt,
    updatedAt: createdAt,
    playbackStyle: AssetPlaybackStyle.image,
    isEdited: false,
  );

  List<UploadTask> stubUploads({bool livePhoto = false}) {
    final mockEntity = MockAssetEntity();
    when(() => mockEntity.isLivePhoto).thenReturn(livePhoto);
    when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
    when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => mockEntity);
    when(() => mockStorageRepository.getFileForAsset(any())).thenAnswer((_) async => File('/path/to/photo.jpg'));
    when(() => mockStorageRepository.getMotionFileForAsset(any())).thenAnswer((_) async => File('/path/to/m.mov'));
    when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => null);
    final enqueued = <UploadTask>[];
    when(() => mockUploadRepository.enqueueBackgroundAll(any())).thenAnswer((invocation) async {
      final tasks = invocation.positionalArguments.first as List<UploadTask>;
      enqueued.addAll(tasks);
      return tasks.map((_) => true).toList();
    });
    return enqueued;
  }

  test('upload: background URLSession tasks give locked candidates the highest priority', () async {
    final timeline = [
      for (var day = 1; day <= 100; day++)
        BackupCandidate(asset: photo('timeline-$day', DateTime(2025, 1, 1).add(Duration(days: day)))),
    ];
    final safetyNet = BackupCandidate(
      asset: photo('safety-net', DateTime(2026)),
      uploadVisibility: UploadVisibility.safetyNet,
    );
    final locked = BackupCandidate(asset: photo('locked', DateTime(2020)), uploadVisibility: UploadVisibility.locked);
    when(
      () => mockBackupRepository.getCandidates('user'),
    ).thenAnswer((_) async => [locked, ...timeline.reversed, safetyNet]);
    final enqueued = stubUploads();

    await sut.uploadBackupCandidates('user');

    expect(enqueued, hasLength(100));
    expect(enqueued.first.taskId, 'locked');
    expect(enqueued.first.fields['visibility'], 'locked');
    expect(enqueued.first.priority, 0);
    expect(enqueued.skip(1).map((task) => task.priority), everyElement(greaterThan(0)));
    expect(enqueued.skip(1).map((task) => task.fields.containsKey('visibility')), everyElement(isFalse));
    expect(enqueued[1].taskId, 'timeline-100');
    expect(enqueued.map((task) => task.taskId), isNot(contains('safety-net')));
  });

  test('a safety-net candidate is enqueued hidden and after timeline candidates', () async {
    final timeline = BackupCandidate(asset: photo('timeline', DateTime(2024)));
    final safetyNet = BackupCandidate(
      asset: photo('safety-net', DateTime(2026)),
      uploadVisibility: UploadVisibility.safetyNet,
    );
    when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [timeline, safetyNet]);
    final enqueued = stubUploads();

    await sut.uploadBackupCandidates('user');

    expect(enqueued.map((task) => task.taskId), ['timeline', 'safety-net']);
    expect(enqueued.last.fields['visibility'], 'hidden');
    expect(enqueued.last.priority, greaterThan(enqueued.first.priority));
  });

  test('the still of a locked live photo is enqueued locked after its video uploads', () async {
    final asset = photo('live', DateTime(2024));
    final void Function(TaskStatusUpdate) onStatus = verify(
      () => mockUploadRepository.onUploadStatus = captureAny(),
    ).captured.first;
    when(
      () => mockBackupRepository.getCandidates('user'),
    ).thenAnswer((_) async => [BackupCandidate(asset: asset, uploadVisibility: UploadVisibility.locked)]);
    when(() => mockLocalAssetRepository.getById(asset.id)).thenAnswer((_) async => asset);
    final enqueued = stubUploads(livePhoto: true);

    await sut.uploadBackupCandidates('user');
    onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete, null, '{"id": "video"}'));
    await pumpEventQueue();

    expect(enqueued, hasLength(2));
    expect(enqueued.first.fields['visibility'], 'locked');
    expect(enqueued.last.fields['livePhotoVideoId'], 'video');
    expect(enqueued.last.fields['visibility'], 'locked');
  });

  test('upload: background tasks mark locked candidates as device imports and no others', () async {
    List<String> metadataKeys(UploadTask task) => [
      for (final item in jsonDecode(task.fields['metadata'] ?? '[]') as List) (item as Map)['key'] as String,
    ];
    final asset = photo('live', DateTime(2024));
    final void Function(TaskStatusUpdate) onStatus = verify(
      () => mockUploadRepository.onUploadStatus = captureAny(),
    ).captured.first;
    when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
      (_) async => [
        BackupCandidate(asset: asset, uploadVisibility: UploadVisibility.locked),
        BackupCandidate(asset: photo('timeline', DateTime(2023))),
        BackupCandidate(asset: photo('safety-net', DateTime(2022)), uploadVisibility: UploadVisibility.safetyNet),
      ],
    );
    when(() => mockLocalAssetRepository.getById(asset.id)).thenAnswer((_) async => asset);
    final enqueued = stubUploads(livePhoto: true);

    await sut.uploadBackupCandidates('user');
    onStatus(TaskStatusUpdate(enqueued.first, TaskStatus.complete, null, '{"id": "video"}'));
    await pumpEventQueue();

    final byId = {for (final task in enqueued) '${task.taskId}:${task.fields['livePhotoVideoId'] ?? ''}': task};
    expect(metadataKeys(byId['live:']!), ['fork-device-import']);
    expect(metadataKeys(byId['live:video']!), ['fork-device-import']);
    expect(metadataKeys(byId['timeline:']!), isEmpty);
    expect(metadataKeys(byId['safety-net:']!), isEmpty);
  });

  group('iOS private asset files', () {
    late MockDeviceAssetFileRepository deviceAssetFiles;
    late BackgroundUploadService iosSut;

    setUp(() {
      deviceAssetFiles = MockDeviceAssetFileRepository();
      iosSut = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
        deviceAssetFiles: deviceAssetFiles,
      );
      when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => null);
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      iosSut.dispose();
    });

    test('upload: on iOS a background task for a hidden photo uploads the native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = photo('hidden', DateTime(2024));
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);
      when(
        () => deviceAssetFiles.getFiles(asset.id),
      ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/IMG_0001.HEIC')));

      final task = await iosSut.getUploadTask(asset, uploadVisibility: UploadVisibility.locked);

      expect(task, isNotNull);
      expect(await task!.filePath(), '/export/IMG_0001.HEIC');
      expect(task.fields['visibility'], 'locked');
    });

    test('upload: on iOS a background hidden live photo sends the native motion part, then the native still', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = photo('hidden-live', DateTime(2024));
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);
      when(() => deviceAssetFiles.getFiles(asset.id)).thenAnswer(
        (_) async => DeviceAssetFiles(file: File('/export/IMG_0002.HEIC'), motionFile: File('/export/IMG_0002.MOV')),
      );

      final motion = await iosSut.getUploadTask(asset, uploadVisibility: UploadVisibility.locked);
      final still = await iosSut.getLivePhotoUploadTask(asset, 'video', uploadVisibility: UploadVisibility.locked);

      expect(await motion!.filePath(), '/export/IMG_0002.MOV');
      expect(motion.fields['visibility'], 'locked');
      expect((jsonDecode(motion.metaData) as Map<String, dynamic>)['isLivePhotos'], isTrue);
      expect(await still!.filePath(), '/export/IMG_0002.HEIC');
      expect(still.fields['livePhotoVideoId'], 'video');
      expect(still.fields['visibility'], 'locked');
    });

    test('upload: on iOS a background safety-net frame always uploads the native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = photo('burst-frame', DateTime(2024));
      final entity = MockAssetEntity();
      when(() => entity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => entity);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => File('/pm/IMG_0003.HEIC'));
      when(
        () => deviceAssetFiles.getFiles(asset.id),
      ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/IMG_0003.HEIC')));

      final task = await iosSut.getUploadTask(asset, uploadVisibility: UploadVisibility.safetyNet);

      expect(await task!.filePath(), '/export/IMG_0003.HEIC');
      expect(task.fields['visibility'], 'hidden');
    });

    test('upload: on Android a background task never asks for a native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final asset = photo('missing', DateTime(2024));
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);

      final task = await iosSut.getUploadTask(asset, uploadVisibility: UploadVisibility.locked);

      expect(task, isNull);
      verifyNever(() => deviceAssetFiles.getFiles(any()));
    });
  });

  group('private upload failures', () {
    late MockUploadFailureReportApiRepository reportApi;
    late void Function(TaskStatusUpdate) onStatus;

    setUp(() {
      reportApi = MockUploadFailureReportApiRepository();
      when(() => reportApi.report(any(), any())).thenAnswer((_) async {});
      sut.dispose();
      sut = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
        failureReports: UploadFailureReportService(reportApi, appVersion: () async => '4.0.0'),
        failureReportDelay: Duration.zero,
      );
      onStatus = verify(() => mockUploadRepository.onUploadStatus = captureAny()).captured.last;
    });

    List<PrivateUploadFailureCounts> sentReports() =>
        verify(() => reportApi.report(captureAny(), '4.0.0')).captured.cast<PrivateUploadFailureCounts>();

    Future<void> settle() async {
      await pumpEventQueue();
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
    }

    test('private failures: failed private URLSession tasks are reported once the run drains', () async {
      final locked = BackupCandidate(asset: photo('locked', DateTime(2024)), uploadVisibility: UploadVisibility.locked);
      final missing = BackupCandidate(
        asset: photo('missing', DateTime(2024)),
        uploadVisibility: UploadVisibility.safetyNet,
      );
      final timeline = BackupCandidate(asset: photo('timeline', DateTime(2024)));
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [locked, missing, timeline]);
      final enqueued = stubUploads();
      when(() => mockStorageRepository.getAssetEntityForAsset(missing.asset)).thenAnswer((_) async => null);

      await sut.uploadBackupCandidates('user');
      await settle();
      verifyNever(() => reportApi.report(any(), any()));

      final byId = {for (final task in enqueued) task.taskId: task};
      onStatus(TaskStatusUpdate(byId['locked']!, TaskStatus.failed, TaskConnectionException('Connection lost')));
      onStatus(TaskStatusUpdate(byId['timeline']!, TaskStatus.failed, TaskHttpException('Server error', 500)));
      await settle();

      final report = sentReports().single;
      expect(report.locked, 1);
      expect(report.safetyNet, 1);
      expect(report.reasons, {'network': 1, 'asset not found': 1});
    });

    test('private failures: cancelled and duplicate URLSession tasks are not reported', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          BackupCandidate(asset: photo('cancelled', DateTime(2024)), uploadVisibility: UploadVisibility.locked),
          BackupCandidate(asset: photo('duplicate', DateTime(2024)), uploadVisibility: UploadVisibility.safetyNet),
        ],
      );
      final enqueued = stubUploads();

      await sut.uploadBackupCandidates('user');
      onStatus(TaskStatusUpdate(enqueued.first, TaskStatus.canceled));
      onStatus(TaskStatusUpdate(enqueued.last, TaskStatus.complete, null, '{"id": "existing", "status": "duplicate"}'));
      await settle();

      verifyNever(() => reportApi.report(any(), any()));
    });

    test('private failures: a URLSession failure delivered on a later launch is still reported', () async {
      final task = await sut.buildUploadTask(
        File('/path/to/photo.jpg'),
        group: kBackupGroup,
        createdAt: DateTime(2024),
        modifiedAt: DateTime(2024),
        taskId: 'late',
        metadata: const UploadTaskMetadata(
          localAssetId: 'late',
          isLivePhotos: false,
          livePhotoVideoId: '',
          uploadVisibility: UploadVisibility.locked,
        ).toJson(),
      );

      onStatus(TaskStatusUpdate(task, TaskStatus.failed, TaskHttpException('Payload too large', 413)));
      await settle();

      final report = sentReports().single;
      expect(report.locked, 1);
      expect(report.reasons, {'too large': 1});
    });

    test('private failures: a locked live photo whose still fails after its video is reported once', () async {
      final asset = photo('live', DateTime(2024));
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [BackupCandidate(asset: asset, uploadVisibility: UploadVisibility.locked)]);
      when(() => mockLocalAssetRepository.getById(asset.id)).thenAnswer((_) async => asset);
      final enqueued = stubUploads(livePhoto: true);

      await sut.uploadBackupCandidates('user');
      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete, null, '{"id": "video"}'));
      await settle();
      verifyNever(() => reportApi.report(any(), any()));

      onStatus(TaskStatusUpdate(enqueued.last, TaskStatus.failed, TaskHttpException('Server error', 500)));
      await settle();

      expect(enqueued, hasLength(2));
      final report = sentReports().single;
      expect(report.locked, 1);
      expect(report.reasons, {'server': 1});
    });

    test('private failures: a report that cannot be sent is dropped quietly', () async {
      when(() => reportApi.report(any(), any())).thenThrow(Exception('offline'));
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          BackupCandidate(asset: photo('missing', DateTime(2024)), uploadVisibility: UploadVisibility.locked),
        ],
      );
      stubUploads();
      when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => null);

      await expectLater(sut.uploadBackupCandidates('user'), completes);
      await settle();

      verify(() => reportApi.report(any(), any())).called(1);
    });
  });
}
