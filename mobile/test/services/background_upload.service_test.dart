import 'dart:async';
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
import 'package:immich_mobile/domain/models/backup/upload_claims.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/upload_temp_file.repository.dart';
import 'package:immich_mobile/repositories/upload_failure_report_api.repository.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../fixtures/asset.stub.dart';
import '../infrastructure/repository.mock.dart';
import '../mocks/asset_entity.mock.dart';
import '../repository.mocks.dart';
import '../service.mocks.dart';

class MockUploadFailureReportApiRepository extends Mock implements UploadFailureReportApiRepository {}

class MockUploadTempFileRepository extends Mock implements UploadTempFileRepository {}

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
    when(() => mockBackupRepository.getMissingMotionCandidates(any())).thenAnswer((_) async => []);
    when(() => mockUploadRepository.getActiveTasks(any())).thenAnswer((_) async => []);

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
        cloudId: null,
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

    for (var pass = 0; pass < 3; pass++) {
      await sut.uploadBackupCandidates('user');
    }

    expect(enqueued, hasLength(102));
    expect(enqueued.first.taskId, 'locked');
    expect(enqueued.first.fields['visibility'], 'locked');
    expect(enqueued.first.priority, 0);
    expect(enqueued.skip(1).map((task) => task.priority), everyElement(greaterThan(0)));
    expect(enqueued.skip(1).take(100).map((task) => task.fields.containsKey('visibility')), everyElement(isFalse));
    expect(enqueued[1].taskId, 'timeline-100');
    expect(enqueued.last.taskId, 'safety-net');
  });

  group('byte budget and hand-off', () {
    const mib = 1 << 20;
    const gib = 1 << 30;
    late UploadClaims claims;
    late Map<String, int> sizes;
    late BackgroundUploadService budgetSut;

    setUp(() {
      claims = UploadClaims();
      sizes = {};
      budgetSut = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
        claims: claims,
        fileSize: (path) async => sizes[p.basenameWithoutExtension(path)] ?? mib,
        freeSpace: () async => 100 * gib,
      );
      when(
        () => mockStorageRepository.getFileForAsset(any()),
      ).thenAnswer((invocation) async => File('/path/to/${invocation.positionalArguments.first as String}.jpg'));
    });

    tearDown(() => budgetSut.dispose());

    List<BackupCandidate> timeline(int count) => [
      for (var index = 0; index < count; index++)
        BackupCandidate(asset: photo('t$index', DateTime(2025).subtract(Duration(days: index)))),
    ];

    List<UploadTask> stubBudgetUploads() {
      final enqueued = stubUploads();
      when(
        () => mockStorageRepository.getFileForAsset(any()),
      ).thenAnswer((invocation) async => File('/path/to/${invocation.positionalArguments.first as String}.jpg'));
      return enqueued;
    }

    test('upload: background tasks are capped by temporary bytes, not by count', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(300));
      final enqueued = stubBudgetUploads();

      await budgetSut.uploadBackupCandidates('user');

      expect(enqueued, hasLength(300));
    });

    test('upload: background tasks stop once twice their file size would exceed the budget', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(20));
      for (var index = 0; index < 20; index++) {
        sizes['t$index'] = 100 * mib;
      }
      final enqueued = stubBudgetUploads();

      await budgetSut.uploadBackupCandidates('user', byteCeiling: gib);

      expect(enqueued.map((task) => task.taskId), ['t0', 't1', 't2', 't3', 't4']);
      expect(claims.isHandedOff('t5'), isFalse);
    });

    test('upload: an asset already queued in the background is not queued again', () async {
      final queued = await budgetSut.buildUploadTask(
        File('/path/to/t0.jpg'),
        group: kBackupGroup,
        createdAt: DateTime(2025),
        modifiedAt: DateTime(2025),
        taskId: 't0',
      );
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [queued]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(3));
      final enqueued = stubBudgetUploads();

      await budgetSut.uploadBackupCandidates('user');

      expect(enqueued.map((task) => task.taskId), ['t1', 't2']);
      expect(claims.claimInProcess('t0'), isFalse);
    });

    test('upload: an asset uploading in-process is never handed to the background queue', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(3));
      final enqueued = stubBudgetUploads();
      claims.claimInProcess('t1');

      await budgetSut.uploadBackupCandidates('user');

      expect(enqueued.map((task) => task.taskId), ['t0', 't2']);
      expect(claims.claimInProcess('t0'), isFalse);
    });

    test('upload: does not top up while the queue still holds more than half the budget', () async {
      sizes['busy'] = 300 * mib;
      final queued = await budgetSut.buildUploadTask(
        File('/path/to/busy.jpg'),
        group: kBackupGroup,
        createdAt: DateTime(2025),
        modifiedAt: DateTime(2025),
        taskId: 'busy',
      );
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [queued]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(3));
      final enqueued = stubBudgetUploads();

      await budgetSut.uploadBackupCandidates('user', byteCeiling: gib);

      expect(enqueued, isEmpty);
      verifyNever(() => mockBackupRepository.getCandidates(any()));
    });

    test('hand-off: a foreground top-up never clears exports that queued or in-process uploads still need', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(2));
      final enqueued = stubBudgetUploads();

      await budgetSut.startHandOff('user');

      expect(enqueued, hasLength(2));
      verifyNever(() => mockStorageRepository.clearCache());
    });

    test('hand-off: a finished background upload tops the queue up again while in the foreground', () async {
      final void Function(TaskStatusUpdate) onStatus = verify(
        () => mockUploadRepository.onUploadStatus = captureAny(),
      ).captured.last;
      final candidates = timeline(2);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => candidates.take(1).toList());
      final enqueued = stubBudgetUploads();
      await budgetSut.startHandOff('user');

      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => candidates);
      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete));
      await pumpEventQueue();

      expect(enqueued.map((task) => task.taskId), ['t0', 't1']);
    });

    group('hand-off: a photo whose queued upload finished', () {
      late void Function(TaskStatusUpdate) onStatus;
      late List<UploadTask> enqueued;
      final original = photo('t0', DateTime(2025)).copyWith(checksum: 'original');

      setUp(() async {
        onStatus = verify(() => mockUploadRepository.onUploadStatus = captureAny()).captured.last;
        when(
          () => mockBackupRepository.getCandidates('user'),
        ).thenAnswer((_) async => [BackupCandidate(asset: original)]);
        enqueued = stubBudgetUploads();
        await budgetSut.startHandOff('user');
        onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete));
        await pumpEventQueue();
      });

      test('is not sent again while the server has not listed it yet', () async {
        await budgetSut.startHandOff('user');

        expect(enqueued, hasLength(1));
      });

      test('is sent again once it was edited on the phone', () async {
        when(
          () => mockBackupRepository.getCandidates('user'),
        ).thenAnswer((_) async => [BackupCandidate(asset: original.copyWith(checksum: 'edited'))]);

        await budgetSut.startHandOff('user');

        expect(enqueued, hasLength(2));
      });
    });

    test('hand-off: once the app leaves the foreground a finished upload queues nothing more', () async {
      final void Function(TaskStatusUpdate) onStatus = verify(
        () => mockUploadRepository.onUploadStatus = captureAny(),
      ).captured.last;
      final candidates = timeline(2);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => candidates.take(1).toList());
      final enqueued = stubBudgetUploads();
      await budgetSut.startHandOff('user');
      budgetSut.stopHandOff();

      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => candidates);
      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete));
      await pumpEventQueue();

      expect(enqueued.map((task) => task.taskId), ['t0']);
    });

    test('hand-off: leaving the foreground stops exporting but still queues what was exported', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(3));
      final enqueued = stubBudgetUploads();
      when(() => mockStorageRepository.getFileForAsset(any())).thenAnswer((invocation) async {
        final id = invocation.positionalArguments.first as String;
        if (id == 't1') {
          budgetSut.stopHandOff();
        }
        return File('/path/to/$id.jpg');
      });

      await budgetSut.startHandOff('user');

      expect(enqueued.map((task) => task.taskId), ['t0', 't1']);
      expect(claims.isHandedOff('t2'), isFalse);
    });

    test('hand-off: a failed background upload is released for the in-process uploader', () async {
      final void Function(TaskStatusUpdate) onStatus = verify(
        () => mockUploadRepository.onUploadStatus = captureAny(),
      ).captured.last;
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => timeline(1));
      final enqueued = stubBudgetUploads();
      await budgetSut.uploadBackupCandidates('user');

      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.failed));
      await pumpEventQueue();

      expect(claims.claimInProcess('t0'), isTrue);
    });

    test('network: background photos and live photos may use mobile data, videos wait for Wi-Fi', () async {
      final video = photo('video', DateTime(2024)).copyWith(type: AssetType.video);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [BackupCandidate(asset: photo('photo', DateTime(2025))), BackupCandidate(asset: video)],
      );
      final enqueued = stubBudgetUploads();

      await budgetSut.uploadBackupCandidates('user');

      final livePhotoStill = await budgetSut.getLivePhotoUploadTask(photo('live', DateTime(2025)), 'motion');
      final byId = {for (final task in enqueued) task.taskId: task};
      expect(byId['photo']!.requiresWiFi, isFalse);
      expect(livePhotoStill!.requiresWiFi, isFalse);
      expect(byId['video']!.requiresWiFi, isTrue);
    });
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
    await sut.uploadBackupCandidates('user');
    await sut.uploadBackupCandidates('user');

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

    group('a live photo whose video photo_manager cannot read', () {
      late LocalAsset asset;

      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        asset = photo('live', DateTime(2024));
        final entity = MockAssetEntity();
        when(() => entity.isLivePhoto).thenReturn(true);
        when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => entity);
        when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => null);
      });

      test('uploads the video from the native export', () async {
        when(() => deviceAssetFiles.getFiles(asset.id)).thenAnswer(
          (_) async => DeviceAssetFiles(file: File('/export/IMG_0003.HEIC'), motionFile: File('/export/IMG_0003.MOV')),
        );

        final task = await iosSut.getUploadTask(asset);

        expect(await task?.filePath(), '/export/IMG_0003.MOV');
        expect(UploadTaskMetadata.fromJson(task!.metaData).isLivePhotos, isTrue);
      });

      test('uploads as a plain still when the library holds no video for it', () async {
        when(
          () => deviceAssetFiles.getFiles(asset.id),
        ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/IMG_0003.HEIC')));

        final task = await iosSut.getUploadTask(asset);

        expect(await task?.filePath(), '/export/IMG_0003.HEIC');
        expect(UploadTaskMetadata.fromJson(task!.metaData).isLivePhotos, isFalse);
        expect(task.fields.containsKey('visibility'), isFalse);
      });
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

      for (var pass = 0; pass < 3; pass++) {
        await sut.uploadBackupCandidates('user');
      }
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

    test('private failures: a report that cannot be sent does not fail the run', () async {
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

  group('run limits, temporary files and upload order', () {
    const mib = 1 << 20;
    const gib = 1 << 30;
    late UploadClaims claims;
    late Map<String, int> sizes;
    late Map<String, int> uploadSizes;
    late int freeBytes;
    late bool onWiFi;
    late bool isServerReachable;
    late MockUploadFailureReportApiRepository reportApi;
    late MockDeviceAssetFileRepository deviceAssetFiles;
    late MockUploadTempFileRepository tempFiles;
    late List<UploadTask> enqueued;
    late void Function(TaskStatusUpdate) onStatus;
    late BackgroundUploadService runSut;

    setUp(() {
      claims = UploadClaims();
      sizes = {};
      uploadSizes = {};
      freeBytes = 100 * gib;
      onWiFi = true;
      isServerReachable = true;
      reportApi = MockUploadFailureReportApiRepository();
      when(() => reportApi.report(any(), any())).thenAnswer((_) async {});
      deviceAssetFiles = MockDeviceAssetFileRepository();
      when(
        () => deviceAssetFiles.getUploadSize(any()),
      ).thenAnswer((invocation) async => uploadSizes[invocation.positionalArguments.first as String]);
      tempFiles = MockUploadTempFileRepository();
      when(() => tempFiles.discard(any())).thenAnswer((_) async {});
      when(() => tempFiles.sweepStaleExports(keepPaths: any(named: 'keepPaths'))).thenAnswer((_) async => 0);
      runSut = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
        claims: claims,
        deviceAssetFiles: deviceAssetFiles,
        failureReports: UploadFailureReportService(reportApi, appVersion: () async => '4.0.0'),
        failureReportDelay: Duration.zero,
        fileSize: (path) async => sizes[p.basenameWithoutExtension(path)] ?? mib,
        freeSpace: () async => freeBytes,
        hasWiFi: () async => onWiFi,
        tempFiles: tempFiles,
        isServerReachable: () async => isServerReachable,
      );
      onStatus = verify(() => mockUploadRepository.onUploadStatus = captureAny()).captured.last;
      enqueued = stubUploads();
      when(
        () => mockStorageRepository.getFileForAsset(any()),
      ).thenAnswer((invocation) async => File('/path/to/${invocation.positionalArguments.first as String}.jpg'));
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      runSut.dispose();
    });

    Future<void> settle() async {
      await pumpEventQueue();
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
    }

    List<PrivateUploadFailureCounts> sentReports() =>
        verify(() => reportApi.report(captureAny(), '4.0.0')).captured.cast<PrivateUploadFailureCounts>();

    BackupCandidate candidate(String id, {UploadVisibility visibility = UploadVisibility.timeline, int day = 0}) =>
        BackupCandidate(
          asset: photo(id, DateTime(2025).subtract(Duration(days: day))),
          uploadVisibility: visibility,
        );

    Future<UploadTask> queuedTask(String id, UploadVisibility visibility, {bool requiresWiFi = false}) =>
        runSut.buildUploadTask(
          File('/path/to/$id.jpg'),
          group: kBackupGroup,
          requiresWiFi: requiresWiFi,
          createdAt: DateTime(2025),
          modifiedAt: DateTime(2025),
          taskId: id,
          metadata: UploadTaskMetadata(
            localAssetId: id,
            isLivePhotos: false,
            livePhotoVideoId: '',
            uploadVisibility: visibility,
          ).toJson(),
        );

    test('back-off: a private upload the server keeps refusing is queued once per run, then reported', () async {
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [candidate('locked', visibility: UploadVisibility.locked)]);

      await runSut.startHandOff('user');
      for (var refused = 0; refused < enqueued.length && refused < 5; refused++) {
        onStatus(TaskStatusUpdate(enqueued[refused], TaskStatus.failed, TaskHttpException('Payload too large', 413)));
        await settle();
      }

      expect(enqueued, hasLength(1));
      final report = sentReports().single;
      expect(report.locked, 1);
      expect(report.reasons, {'too large': 1});
    });

    test('back-off: an upload that keeps losing the connection is tried at most twice in a run', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate('t0')]);

      await runSut.startHandOff('user');
      for (var lost = 0; lost < enqueued.length && lost < 5; lost++) {
        onStatus(TaskStatusUpdate(enqueued[lost], TaskStatus.failed, TaskConnectionException('Connection lost')));
        await settle();
      }

      expect(enqueued, hasLength(2));
    });

    group('server trouble', () {
      setUp(() {
        when(
          () => mockBackupRepository.getCandidates('user'),
        ).thenAnswer((_) async => [for (var i = 0; i < 40; i++) candidate('t$i', day: i)]);
        for (var i = 0; i < 40; i++) {
          sizes['t$i'] = 200 * mib;
        }
      });

      Future<void> failAll(TaskException exception) async {
        for (var next = 0; next < enqueued.length; next++) {
          onStatus(TaskStatusUpdate(enqueued[next], TaskStatus.failed, exception));
          await settle();
        }
      }

      test('a rejected login ends the run instead of exporting the whole library', () async {
        await runSut.startHandOff('user');
        final firstLoad = enqueued.length;
        expect(firstLoad, lessThan(40));

        await failAll(TaskHttpException('Unauthorised', HttpStatus.unauthorized));

        expect(enqueued, hasLength(firstLoad));
      });

      test('a server that cannot be reached ends the run, and the next run starts afresh', () async {
        isServerReachable = false;
        await runSut.startHandOff('user');

        await failAll(TaskHttpException('Bad gateway', HttpStatus.badGateway));
        expect(enqueued.length, lessThan(40));

        isServerReachable = true;
        final beforeNextRun = enqueued.length;
        await runSut.startHandOff('user');
        expect(enqueued.length, greaterThan(beforeNextRun));
      });

      test('a few files that always fail do not end the run while the server answers', () async {
        await runSut.startHandOff('user');

        await failAll(TaskHttpException('Internal error', HttpStatus.internalServerError));

        expect({for (final task in enqueued) task.taskId}, hasLength(40));
      });
    });

    test('temp files: on iOS every final state discards the files the upload used', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          candidate('failed'),
          candidate('cancelled', day: 1),
          candidate('missing', day: 2),
          candidate('done', day: 3),
        ],
      );
      await runSut.uploadBackupCandidates('user');
      final byId = {for (final task in enqueued) task.taskId: task};

      onStatus(TaskStatusUpdate(byId['failed']!, TaskStatus.failed));
      onStatus(TaskStatusUpdate(byId['cancelled']!, TaskStatus.canceled));
      onStatus(TaskStatusUpdate(byId['missing']!, TaskStatus.notFound));
      onStatus(TaskStatusUpdate(byId['done']!, TaskStatus.complete));
      await settle();

      for (final id in ['failed', 'cancelled', 'missing', 'done']) {
        verify(() => tempFiles.discard('/path/to/$id.jpg')).called(1);
      }
    });

    test(
      'temp files: on iOS a locked live photo refused by the budget is discarded whole, not exported again',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        freeBytes = 3 * gib;
        sizes['IMG_0001'] = gib;
        when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => null);
        when(() => deviceAssetFiles.getFiles('live')).thenAnswer(
          (_) async => DeviceAssetFiles(
            file: File('/export/immich-asset-files/x/IMG_0001.HEIC'),
            motionFile: File('/export/immich-asset-files/x/motion/IMG_0001.MOV'),
          ),
        );
        when(
          () => mockBackupRepository.getCandidates('user'),
        ).thenAnswer((_) async => [candidate('live', visibility: UploadVisibility.locked)]);

        await runSut.uploadBackupCandidates('user');
        await runSut.uploadBackupCandidates('user');

        expect(enqueued, isEmpty);
        verify(() => tempFiles.discard('/export/immich-asset-files/x/motion/IMG_0001.MOV')).called(1);
        verify(() => deviceAssetFiles.getFiles('live')).called(1);
      },
    );

    test('temp files: on iOS a run sweeps stale exports instead of clearing the whole temporary folder', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => []);

      await runSut.uploadBackupCandidates('user');

      verifyNever(() => mockStorageRepository.clearCache());
      verify(() => tempFiles.sweepStaleExports(keepPaths: const {})).called(1);
    });

    test('budget: on iOS an item too big for free space is never exported and later items still queue', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      freeBytes = 4 * gib;
      uploadSizes['huge'] = 5 * gib;
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          candidate('huge', visibility: UploadVisibility.locked),
          candidate('t0'),
          candidate('t1', day: 1),
          candidate('t2', day: 2),
        ],
      );

      await runSut.uploadBackupCandidates('user');
      await runSut.uploadBackupCandidates('user');

      verifyNever(() => deviceAssetFiles.getFiles('huge'));
      expect(enqueued.map((task) => task.taskId), ['t0', 't1', 't2']);
    });

    test('budget: on iOS an item waiting for the queue to drain does not hold back smaller items', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final busy = await queuedTask('busy', UploadVisibility.timeline);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [busy]);
      uploadSizes['big'] = 600 * mib;
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [candidate('big'), candidate('small', day: 1)]);

      await runSut.uploadBackupCandidates('user', byteCeiling: gib);

      verifyNever(() => mockStorageRepository.getFileForAsset('big'));
      expect(enqueued.map((task) => task.taskId), ['small']);
      expect(claims.isHandedOff('big'), isFalse);
    });

    test('order: timeline uploads are not queued while a locked upload is still queued', () async {
      final locked = await queuedTask('locked', UploadVisibility.locked);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [locked]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate('t0')]);

      await runSut.uploadBackupCandidates('user');

      expect(enqueued, isEmpty);
    });

    test('order: timeline waits for locked uploads queued in the same pass, safety net waits for timeline', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          candidate('locked', visibility: UploadVisibility.locked),
          candidate('t0'),
          candidate('net', visibility: UploadVisibility.safetyNet),
        ],
      );

      await runSut.startHandOff('user');
      expect(enqueued.map((task) => task.taskId), ['locked']);

      onStatus(TaskStatusUpdate(enqueued.last, TaskStatus.complete));
      await settle();
      expect(enqueued.map((task) => task.taskId), ['locked', 't0']);

      onStatus(TaskStatusUpdate(enqueued.last, TaskStatus.complete));
      await settle();
      expect(enqueued.map((task) => task.taskId), ['locked', 't0', 'net']);
    });

    test('private failures: a private item that can never fit free space is reported once per run', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      freeBytes = 4 * gib;
      uploadSizes['huge'] = 5 * gib;
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          candidate('huge', visibility: UploadVisibility.locked),
          candidate('net', visibility: UploadVisibility.safetyNet),
          candidate('t0'),
        ],
      );
      uploadSizes['net'] = 5 * gib;
      uploadSizes['t0'] = 5 * gib;

      await runSut.uploadBackupCandidates('user');
      await settle();
      await runSut.uploadBackupCandidates('user');
      await settle();

      final report = sentReports().single;
      expect(report.locked, 1);
      expect(report.safetyNet, 1);
      expect(report.reasons, {'too large for free space': 2});
    });

    test('order: a locked video waiting for Wi-Fi does not hold back timeline uploads on mobile data', () async {
      onWiFi = false;
      final waiting = await queuedTask('waiting', UploadVisibility.locked, requiresWiFi: true);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [waiting]);
      final lockedVideo = photo('video', DateTime(2025)).copyWith(type: AssetType.video);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [BackupCandidate(asset: lockedVideo, uploadVisibility: UploadVisibility.locked), candidate('t0')],
      );

      await runSut.uploadBackupCandidates('user');

      expect(enqueued.map((task) => task.taskId), ['video', 't0']);
    });

    test('budget: videos waiting for Wi-Fi do not use up the room for photos on mobile data', () async {
      onWiFi = false;
      final waiting = await queuedTask('waiting', UploadVisibility.timeline, requiresWiFi: true);
      sizes['waiting'] = 900 * mib;
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [waiting]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate('t0')]);

      await runSut.uploadBackupCandidates('user', byteCeiling: 2 * gib);

      expect(enqueued.map((task) => task.taskId), ['t0']);
    });

    test('budget: videos waiting for Wi-Fi still limit how many more videos are exported', () async {
      onWiFi = false;
      final waiting = await queuedTask('waiting', UploadVisibility.timeline, requiresWiFi: true);
      sizes['waiting'] = 900 * mib;
      sizes['video'] = 900 * mib;
      final video = photo('video', DateTime(2025)).copyWith(type: AssetType.video);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [waiting]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [BackupCandidate(asset: video)]);

      await runSut.uploadBackupCandidates('user', byteCeiling: 2 * gib);

      expect(enqueued, isEmpty);
    });

    test('queue: a photo that cannot be prepared does not hold back the ones behind it', () async {
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [candidate('broken'), candidate('fine')]);
      when(
        () => mockAssetMediaRepository.getOriginalFilename('broken'),
      ).thenThrow(PlatformException(code: 'PHPhotosError'));

      await runSut.uploadBackupCandidates('user');

      expect(enqueued.map((task) => task.taskId), ['fine']);
      expect(claims.claimInProcess('broken'), isTrue);
    });

    test('live photo: a still that cannot be queued is free to be tried again', () async {
      final live = candidate('live');
      enqueued = stubUploads(livePhoto: true);
      when(() => mockLocalAssetRepository.getById('live')).thenAnswer((_) async => live.asset);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [live]);
      when(() => mockStorageRepository.getFileForAsset(any())).thenAnswer((_) async => null);
      await runSut.uploadBackupCandidates('user');
      expect(claims.claimInProcess('live'), isFalse);

      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete, null, '{"id":"motion"}'));
      await settle();

      expect(claims.claimInProcess('live'), isTrue);
    });

    group('live photo: one the server holds without its video', () {
      late List<(int, int)> progress;

      Future<void> repair({bool phoneHasVideo = true}) async {
        final live = BackupCandidate(asset: photo('live', DateTime(2025)).copyWith(checksum: 'live'), addsMotion: true);
        progress = [];
        enqueued = stubUploads(livePhoto: phoneHasVideo);
        when(() => mockLocalAssetRepository.getById('live')).thenAnswer((_) async => live.asset);
        when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => []);
        when(() => mockBackupRepository.getMissingMotionCandidates('user')).thenAnswer((_) async => [live]);
        await runSut.startHandOff('user', onVisibleProgress: (done, total) => progress.add((done, total)));
      }

      test('sends the video, then the still that names it, without touching her progress', () async {
        await repair();
        onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete, null, '{"id":"video"}'));
        await settle();
        expect(enqueued, hasLength(2));
        expect(enqueued.last.fields['livePhotoVideoId'], 'video');

        onStatus(TaskStatusUpdate(enqueued.last, TaskStatus.complete, null, '{"id":"still","status":"duplicate"}'));
        await settle();

        expect(enqueued, hasLength(2));
        expect(claims.isAnswered('live', 'live'), isTrue);
        expect(progress.toSet(), {(0, 0)});
        verifyNever(() => mockAssetService.stackEditedUpload(any(), any(), any()));
      });

      test('does not send the still again when the video is refused', () async {
        await repair();
        onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.failed, TaskHttpException('Payload too large', 413)));
        await settle();

        expect(enqueued, hasLength(1));
        expect(claims.isAnswered('live', 'live'), isTrue);
      });

      test('sends nothing when the phone has no video either', () async {
        await repair(phoneHasVideo: false);

        expect(enqueued, isEmpty);
      });
    });

    group('live photo: a video the server refuses', () {
      late BackupCandidate live;

      Future<void> refuse({
        UploadVisibility visibility = UploadVisibility.timeline,
        String message = 'Payload too large',
        int status = 413,
      }) async {
        live = candidate('live', visibility: visibility);
        enqueued = stubUploads(livePhoto: true);
        when(() => mockLocalAssetRepository.getById('live')).thenAnswer((_) async => live.asset);
        when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [live]);
        await runSut.startHandOff('user');
        onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.failed, TaskHttpException(message, status)));
        await settle();
      }

      test('does not cost the still', () async {
        await refuse();

        expect(enqueued, hasLength(2));
        expect(enqueued.last.group, kBackupLivePhotoGroup);
        expect(enqueued.last.fields.containsKey('livePhotoVideoId'), isFalse);
      });

      test('is reported for a private photo even though its still went up', () async {
        await refuse(visibility: UploadVisibility.locked);
        verifyNever(() => reportApi.report(any(), any()));

        onStatus(TaskStatusUpdate(enqueued.last, TaskStatus.complete, null, '{"id":"still"}'));
        await settle();

        final report = sentReports().single;
        expect(report.locked, 1);
        expect(report.reasons, {'live photo video refused': 1});
      });

      test('because the account is full keeps the still back', () async {
        await refuse(message: '{"message":"Quota has been exceeded!"}', status: 400);

        expect(enqueued, hasLength(1));
      });
    });

    test('order: locked uploads that may go now still hold back timeline uploads on mobile data', () async {
      onWiFi = false;
      final lockedPhoto = await queuedTask('lockedPhoto', UploadVisibility.locked);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [lockedPhoto]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate('t0')]);

      await runSut.uploadBackupCandidates('user');

      expect(enqueued, isEmpty);
    });

    test('order: on Wi-Fi a queued locked video still holds back timeline uploads', () async {
      final lockedVideo = await queuedTask('video', UploadVisibility.locked, requiresWiFi: true);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [lockedVideo]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate('t0')]);

      await runSut.uploadBackupCandidates('user');

      expect(enqueued, isEmpty);
    });

    test('order: a timeline video waiting for Wi-Fi does not hold back safety-net uploads on mobile data', () async {
      onWiFi = false;
      final waiting = await queuedTask('waiting', UploadVisibility.timeline, requiresWiFi: true);
      final timelinePhoto = await queuedTask('photo', UploadVisibility.timeline);
      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [waiting]);
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [candidate('net', visibility: UploadVisibility.safetyNet)]);

      await runSut.uploadBackupCandidates('user');
      expect(enqueued.map((task) => task.taskId), ['net']);

      when(() => mockUploadRepository.getActiveTasks(kBackupGroup)).thenAnswer((_) async => [timelinePhoto]);
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [candidate('net2', visibility: UploadVisibility.safetyNet)]);

      await runSut.uploadBackupCandidates('user');
      expect(enqueued.map((task) => task.taskId), ['net']);
    });

    test('check-in: only a finished timeline URLSession upload records the time of the last upload', () async {
      var recorded = 0;
      runSut.dispose();
      runSut = BackgroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockLocalAssetRepository,
        mockBackupRepository,
        mockAssetMediaRepository,
        mockAssetService,
        claims: claims,
        onTimelineUpload: () async => recorded += 1,
      );
      onStatus = verify(() => mockUploadRepository.onUploadStatus = captureAny()).captured.last;
      final locked = await queuedTask('locked', UploadVisibility.locked);
      final net = await queuedTask('net', UploadVisibility.safetyNet);
      final timeline = await queuedTask('t0', UploadVisibility.timeline);
      final failed = await queuedTask('t1', UploadVisibility.timeline);

      onStatus(TaskStatusUpdate(locked, TaskStatus.complete));
      onStatus(TaskStatusUpdate(net, TaskStatus.complete));
      onStatus(TaskStatusUpdate(failed, TaskStatus.failed));
      await settle();
      expect(recorded, 0);

      onStatus(TaskStatusUpdate(timeline, TaskStatus.complete));
      await settle();
      expect(recorded, 1);
    });

    test('progress: reports finished timeline uploads, never queued, locked or safety-net ones', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          candidate('locked', visibility: UploadVisibility.locked),
          candidate('t0'),
          candidate('t1', day: 1),
          candidate('net', visibility: UploadVisibility.safetyNet),
        ],
      );
      final reports = <(int, int)>[];

      await runSut.startHandOff('user', onVisibleProgress: (done, total) => reports.add((done, total)));
      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete));
      await settle();
      expect(reports, [(0, 2)]);

      for (final id in ['t0', 't1']) {
        onStatus(TaskStatusUpdate(enqueued.firstWhere((task) => task.taskId == id), TaskStatus.complete));
        await settle();
      }

      expect(reports, [(0, 2), (1, 2), (2, 2)]);
    });

    test('settle: a background run settles once everything it queued has finished', () async {
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate('t0')]);
      var settled = false;

      await runSut.startHandOff('user');
      unawaited(runSut.whenSettled().then((_) => settled = true));
      await settle();
      expect(settled, isFalse);

      when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => []);
      onStatus(TaskStatusUpdate(enqueued.single, TaskStatus.complete));
      await settle();

      expect(settled, isTrue);
    });
  });
}
