import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:immich_mobile/platform/connectivity_api.g.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:immich_mobile/repositories/upload_failure_report_api.repository.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../api.mocks.dart';
import '../fixtures/asset.stub.dart';
import '../infrastructure/repository.mock.dart';
import '../mocks/asset_entity.mock.dart';
import '../repository.mocks.dart';
import '../service.mocks.dart';

class MockUploadFailureReportApiRepository extends Mock implements UploadFailureReportApiRepository {}

void main() {
  late ForegroundUploadService sut;
  late MockUploadRepository mockUploadRepository;
  late MockStorageRepository mockStorageRepository;
  late MockBackupRepository mockBackupRepository;
  late MockConnectivityApi mockConnectivityApi;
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

    await Store.put(StoreKey.serverEndpoint, 'http://demo.immich.app');

    registerFallbackValue(File('file'));
    registerFallbackValue(<String, String>{});
    registerFallbackValue(const PrivateUploadFailureCounts(locked: 0, safetyNet: 0, reasons: {}));
    registerFallbackValue(LocalAssetStub.image1);
  });

  setUp(() {
    mockUploadRepository = MockUploadRepository();
    mockStorageRepository = MockStorageRepository();
    mockBackupRepository = MockBackupRepository();
    mockConnectivityApi = MockConnectivityApi();
    mockAssetMediaRepository = MockAssetMediaRepository();
    mockAssetService = MockAssetService();
    when(() => mockAssetService.getLocalAsset(any())).thenAnswer((_) async => null);
    when(() => mockAssetService.stackEditedUpload(any(), any(), any())).thenAnswer((_) async {});
    when(() => mockBackupRepository.markIfUnsupported(any(), any())).thenAnswer((_) async => false);
    when(() => mockBackupRepository.getMissingMotionCandidates(any())).thenAnswer((_) async => []);

    sut = ForegroundUploadService(
      mockUploadRepository,
      mockStorageRepository,
      mockBackupRepository,
      mockConnectivityApi,
      mockAssetMediaRepository,
      mockAssetService,
    );
  });

  List<Map<String, String>> captureFields() {
    final captured = <Map<String, String>>[];
    when(
      () => mockUploadRepository.uploadFile(
        file: any(named: 'file'),
        originalFileName: any(named: 'originalFileName'),
        fields: any(named: 'fields'),
        cancelToken: any(named: 'cancelToken'),
        onProgress: any(named: 'onProgress'),
        logContext: any(named: 'logContext'),
      ),
    ).thenAnswer((invocation) async {
      final fields = invocation.namedArguments[#fields] as Map<String, String>;
      captured.add(Map.of(fields));
      return UploadResult.success(remoteAssetId: 'remote-${captured.length}');
    });
    return captured;
  }

  List<String> captureOriginalFileNames() {
    final captured = <String>[];
    when(
      () => mockUploadRepository.uploadFile(
        file: any(named: 'file'),
        originalFileName: any(named: 'originalFileName'),
        fields: any(named: 'fields'),
        cancelToken: any(named: 'cancelToken'),
        onProgress: any(named: 'onProgress'),
        logContext: any(named: 'logContext'),
      ),
    ).thenAnswer((invocation) async {
      captured.add(invocation.namedArguments[#originalFileName] as String);
      return UploadResult.success(remoteAssetId: 'remote-${captured.length}');
    });
    return captured;
  }

  group('uploadSingleAsset', () {
    test('should upload the motion part hidden and keep the still image visible', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/still.heic');
      final videoFile = File('/path/to/motion.mov');

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => videoFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'live.heic');

      final captured = captureFields();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      expect(captured, hasLength(2));
      expect(captured[0]['visibility'], equals('hidden'));
      expect(captured[0].containsKey('livePhotoVideoId'), isFalse);
      expect(captured[1].containsKey('visibility'), isFalse);
      expect(captured[1]['livePhotoVideoId'], equals('remote-1'));
    });

    test('should not set visibility for a regular photo', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/photo.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'photo.jpg');

      final captured = captureFields();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      expect(captured, hasLength(1));
      expect(captured[0].containsKey('visibility'), isFalse);
    });

    test('corrects the extension when iOS returns a rendered file for a .dng asset', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/IMG_6499.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'IMG_6499.dng');

      final names = captureOriginalFileNames();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      expect(names, equals(['IMG_6499.jpg']));
    });

    test('keeps the .dng extension for a genuine RAW original', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/IMG_5210.dng');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'IMG_5210.dng');

      final names = captureOriginalFileNames();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      expect(names, equals(['IMG_5210.dng']));
    });

    test('borrows the extension from the asset name for an extensionless name (DJI/Fusion)', () async {
      final asset = LocalAssetStub.image1;
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/DJI_0001');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'DJI_0001');

      final names = captureOriginalFileNames();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      expect(names, equals(['DJI_0001.jpg']));
    });

    test('stacks a plain photo after its upload', () async {
      final asset = LocalAssetStub.image1.copyWith(checksum: 'sha');
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/photo.jpg');

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'photo.jpg');
      captureFields();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      verify(() => mockAssetService.getLocalAsset(asset.id)).called(1);
      verify(() => mockAssetService.stackEditedUpload(asset.localId!, 'remote-1', 'sha')).called(1);
      verifyNoMoreInteractions(mockAssetService);
    });

    test('stacks the still of a live photo, not its video', () async {
      final asset = LocalAssetStub.image1.copyWith(checksum: 'sha');
      final mockEntity = MockAssetEntity();
      final stillFile = File('/path/to/still.heic');
      final videoFile = File('/path/to/motion.mov');

      when(() => mockEntity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => stillFile);
      when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => videoFile);
      when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'live.heic');
      captureFields();

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      verify(() => mockAssetService.getLocalAsset(asset.id)).called(1);
      verify(() => mockAssetService.stackEditedUpload(asset.localId!, 'remote-2', 'sha')).called(1);
      verifyNoMoreInteractions(mockAssetService);
    });

    test('does not upload a photo the server already has', () async {
      final asset = LocalAssetStub.image1.copyWith(checksum: 'sha');
      final succeeded = <String>[];
      when(() => mockAssetService.getLocalAsset(asset.id)).thenAnswer((_) async => asset.copyWith(remoteId: 'remote'));

      await sut.uploadSingleAsset(
        asset,
        null,
        callbacks: UploadCallbacks(onSuccess: (_, remoteId) => succeeded.add(remoteId)),
      );

      expect(succeeded, equals(['remote']));
      verify(() => mockAssetService.stackEditedUpload(asset.localId!, 'remote', 'sha')).called(1);
      verifyZeroInteractions(mockStorageRepository);
      verifyZeroInteractions(mockUploadRepository);
    });
  });

  group('uploadCandidates', () {
    test('skips and reports a file the server does not accept in both backup runs and manual upload', () async {
      final refused = LocalAssetStub.image1;
      final accepted = LocalAssetStub.image2;
      final mockEntity = MockAssetEntity();
      final errors = <String>[];
      final callbacks = UploadCallbacks(onError: (id, _) => errors.add(id));

      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
      when(() => mockStorageRepository.getAssetEntityForAsset(refused)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.getAssetEntityForAsset(accepted)).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(any())).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(refused.id)).thenAnswer((_) async => File('/path/AAAAA.djvu'));
      when(() => mockStorageRepository.getFileForAsset(accepted.id)).thenAnswer((_) async => File('/path/IMG_1.JPG'));
      when(() => mockAssetMediaRepository.getOriginalFilename(refused.id)).thenAnswer((_) async => 'AAAAA');
      when(() => mockAssetMediaRepository.getOriginalFilename(accepted.id)).thenAnswer((_) async => 'IMG_1.JPG');
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [BackupCandidate(asset: refused), BackupCandidate(asset: accepted)]);
      when(() => mockBackupRepository.markIfUnsupported(refused.id, '.djvu')).thenAnswer((_) async => true);
      when(() => mockConnectivityApi.getCapabilities()).thenAnswer((_) async => [NetworkCapability.unmetered]);
      final uploaded = captureOriginalFileNames();

      await sut.uploadCandidates('user', Completer(), callbacks: callbacks);
      await sut.uploadCandidates('user', Completer(), callbacks: callbacks, useSequentialUpload: true);

      expect(uploaded, ['IMG_1.JPG', 'IMG_1.JPG']);
      expect(errors, [refused.localId, refused.localId]);

      await sut.uploadManual([refused], callbacks: callbacks);

      expect(uploaded, hasLength(2));
      expect(errors, [refused.localId, refused.localId, refused.localId]);
    });
  });

  Future<List<Map<String, String>>> uploadOne(BackupCandidate candidate, {required bool livePhoto}) async {
    final asset = candidate.asset;
    final mockEntity = MockAssetEntity();
    when(() => mockEntity.isLivePhoto).thenReturn(livePhoto);
    when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
    when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => mockEntity);
    when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
    when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => File('/path/still.heic'));
    when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => File('/path/motion.mov'));
    when(() => mockAssetMediaRepository.getOriginalFilename(asset.id)).thenAnswer((_) async => 'IMG_1.HEIC');
    when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => [candidate]);
    when(() => mockConnectivityApi.getCapabilities()).thenAnswer((_) async => [NetworkCapability.unmetered]);
    final captured = captureFields();

    await sut.uploadCandidates('user', Completer());

    return captured;
  }

  test('upload: a locked candidate is sent with visibility locked', () async {
    final still = await uploadOne(
      BackupCandidate(asset: LocalAssetStub.image1, uploadVisibility: UploadVisibility.locked),
      livePhoto: false,
    );
    final live = await uploadOne(
      BackupCandidate(asset: LocalAssetStub.image2, uploadVisibility: UploadVisibility.locked),
      livePhoto: true,
    );

    expect(still.map((fields) => fields['visibility']), ['locked']);
    expect(live.map((fields) => fields['visibility']), ['locked', 'locked']);
    expect(live.last['livePhotoVideoId'], 'remote-1');
  });

  test('upload: a safety-net candidate is sent with visibility hidden', () async {
    final still = await uploadOne(
      BackupCandidate(asset: LocalAssetStub.image1, uploadVisibility: UploadVisibility.safetyNet),
      livePhoto: false,
    );
    final live = await uploadOne(
      BackupCandidate(asset: LocalAssetStub.image2, uploadVisibility: UploadVisibility.safetyNet),
      livePhoto: true,
    );

    expect(still.map((fields) => fields['visibility']), ['hidden']);
    expect(live.map((fields) => fields['visibility']), ['hidden', 'hidden']);
    expect(live.last['livePhotoVideoId'], 'remote-1');
  });

  test('a timeline candidate is sent without a visibility field', () async {
    final still = await uploadOne(BackupCandidate(asset: LocalAssetStub.image1), livePhoto: false);

    expect(still.single.containsKey('visibility'), isFalse);
  });

  group('shared upload rules', () {
    late UploadClaims claims;

    setUp(() {
      claims = UploadClaims();
      sut = ForegroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockBackupRepository,
        mockConnectivityApi,
        mockAssetMediaRepository,
        mockAssetService,
        claims: claims,
      );
    });

    Future<List<String>> uploadAll(List<LocalAsset> assets, {required bool onWifi}) async {
      final mockEntity = MockAssetEntity();
      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
      when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(any())).thenAnswer((_) async => true);
      when(
        () => mockStorageRepository.getFileForAsset(any()),
      ).thenAnswer((invocation) async => File('/path/${invocation.positionalArguments.first as String}.jpg'));
      when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => null);
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [for (final asset in assets) BackupCandidate(asset: asset)]);
      when(
        () => mockConnectivityApi.getCapabilities(),
      ).thenAnswer((_) async => onWifi ? [NetworkCapability.unmetered] : [NetworkCapability.cellular]);
      final names = captureOriginalFileNames();

      await sut.uploadCandidates('user', Completer());

      return [for (final name in names) p.basenameWithoutExtension(name)];
    }

    test('network: on mobile data photos upload in-process and videos wait for Wi-Fi', () async {
      final video = LocalAssetStub.image2.copyWith(id: 'video', name: 'video.mov', type: AssetType.video);
      final livePhoto = LocalAssetStub.image2.copyWith(
        id: 'live',
        name: 'live.heic',
        playbackStyle: AssetPlaybackStyle.livePhoto,
      );

      final uploaded = await uploadAll([LocalAssetStub.image1, livePhoto, video], onWifi: false);

      expect(uploaded, unorderedEquals(['image1', 'live']));
    });

    test('network: on Wi-Fi videos upload in-process too', () async {
      final video = LocalAssetStub.image2.copyWith(id: 'video', name: 'video.mov', type: AssetType.video);

      final uploaded = await uploadAll([LocalAssetStub.image1, video], onWifi: true);

      expect(uploaded, unorderedEquals(['image1', 'video']));
    });

    test('network: a video waits for Wi-Fi when Wi-Fi drops part-way through the run', () async {
      final video = LocalAssetStub.image2.copyWith(id: 'video', name: 'video.mov', type: AssetType.video);
      final mockEntity = MockAssetEntity();
      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
      when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(any())).thenAnswer((_) async => true);
      when(
        () => mockStorageRepository.getFileForAsset(any()),
      ).thenAnswer((invocation) async => File('/path/${invocation.positionalArguments.first as String}.jpg'));
      when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => null);
      when(
        () => mockBackupRepository.getCandidates('user'),
      ).thenAnswer((_) async => [BackupCandidate(asset: LocalAssetStub.image1), BackupCandidate(asset: video)]);
      var onWifi = true;
      when(
        () => mockConnectivityApi.getCapabilities(),
      ).thenAnswer((_) async => onWifi ? [NetworkCapability.unmetered] : [NetworkCapability.cellular]);
      final uploaded = <String>[];
      when(
        () => mockUploadRepository.uploadFile(
          file: any(named: 'file'),
          originalFileName: any(named: 'originalFileName'),
          fields: any(named: 'fields'),
          cancelToken: any(named: 'cancelToken'),
          onProgress: any(named: 'onProgress'),
          logContext: any(named: 'logContext'),
        ),
      ).thenAnswer((invocation) async {
        uploaded.add(p.basenameWithoutExtension(invocation.namedArguments[#originalFileName] as String));
        onWifi = false;
        return UploadResult.success(remoteAssetId: 'remote-${uploaded.length}');
      });

      await sut.uploadCandidates('user', Completer(), useSequentialUpload: true);

      expect(uploaded, ['image1']);
      expect(claims.claimHandOff('video'), isTrue);
    });

    group('when uploads fail', () {
      final photos = [
        for (var index = 0; index < 30; index++)
          LocalAssetStub.image1.copyWith(id: 'photo-$index', name: 'photo-$index.jpg', checksum: 'sum-$index'),
      ];
      late List<String> attempted;
      late UploadResult Function(String name) answer;

      setUp(() {
        attempted = [];
        final mockEntity = MockAssetEntity();
        when(() => mockEntity.isLivePhoto).thenReturn(false);
        when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
        when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => mockEntity);
        when(() => mockStorageRepository.isAssetAvailableLocally(any())).thenAnswer((_) async => true);
        when(
          () => mockStorageRepository.getFileForAsset(any()),
        ).thenAnswer((invocation) async => File('/path/${invocation.positionalArguments.first as String}.jpg'));
        when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => null);
        when(() => mockConnectivityApi.getCapabilities()).thenAnswer((_) async => [NetworkCapability.unmetered]);
        when(
          () => mockBackupRepository.getCandidates('user'),
        ).thenAnswer((_) async => [for (final asset in photos) BackupCandidate(asset: asset)]);
        when(
          () => mockUploadRepository.uploadFile(
            file: any(named: 'file'),
            originalFileName: any(named: 'originalFileName'),
            fields: any(named: 'fields'),
            cancelToken: any(named: 'cancelToken'),
            onProgress: any(named: 'onProgress'),
            logContext: any(named: 'logContext'),
          ),
        ).thenAnswer((invocation) async {
          final name = p.basenameWithoutExtension(invocation.namedArguments[#originalFileName] as String);
          attempted.add(name);
          return answer(name);
        });
      });

      ForegroundUploadService withServer({required bool isReachable}) => ForegroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockBackupRepository,
        mockConnectivityApi,
        mockAssetMediaRepository,
        mockAssetService,
        claims: claims,
        isServerReachable: () async => isReachable,
      );

      test('an unreachable server ends the pass instead of failing the whole library', () async {
        answer = (_) => UploadResult.error(errorMessage: 'SocketException: no route to host');

        await withServer(isReachable: false).uploadCandidates('user', Completer());

        expect(attempted.length, lessThan(10));
      });

      test('photos the server cannot take do not hold back the ones behind them', () async {
        answer = (name) => int.parse(name.split('-').last) < 10
            ? UploadResult.error(statusCode: 500, errorMessage: 'Internal server error')
            : UploadResult.success(remoteAssetId: 'remote-$name');

        await withServer(isReachable: true).uploadCandidates('user', Completer());

        expect(attempted, hasLength(30));
      });

      test('a rejected login ends the pass', () async {
        answer = (_) => UploadResult.error(statusCode: 401, errorMessage: 'Invalid user token');

        await withServer(isReachable: true).uploadCandidates('user', Completer());

        expect(attempted.length, lessThan(10));
      });

      test('a file the server refuses is not sent again until it changes', () async {
        answer = (_) => UploadResult.error(statusCode: 400, errorMessage: 'Unsupported file');
        final service = withServer(isReachable: true);

        await service.uploadCandidates('user', Completer());
        await service.uploadCandidates('user', Completer());
        expect(attempted, hasLength(30));

        when(
          () => mockBackupRepository.getCandidates('user'),
        ).thenAnswer((_) async => [BackupCandidate(asset: photos.first.copyWith(checksum: 'edited'))]);
        await service.uploadCandidates('user', Completer());
        expect(attempted, hasLength(31));
      });
    });

    test('hand-off: an asset queued in the background is not also uploaded in-process', () async {
      claims.claimHandOff(LocalAssetStub.image1.id);

      final uploaded = await uploadAll([LocalAssetStub.image1, LocalAssetStub.image2], onWifi: true);

      expect(uploaded, ['image2']);
      expect(claims.claimHandOff(LocalAssetStub.image2.id), isFalse);
    });

    test('hand-off: on iOS the in-process uploader never clears exports the background queue needs', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await uploadAll([LocalAssetStub.image1], onWifi: true);

      verifyNever(() => mockStorageRepository.clearCache());
    });
  });

  test('upload: a locked candidate is marked as a device import and other candidates are not', () async {
    List<String> metadataKeys(Map<String, String> fields) => [
      for (final item in jsonDecode(fields['metadata'] ?? '[]') as List) (item as Map)['key'] as String,
    ];

    final locked = await uploadOne(
      BackupCandidate(asset: LocalAssetStub.image2, uploadVisibility: UploadVisibility.locked),
      livePhoto: true,
    );
    final safetyNet = await uploadOne(
      BackupCandidate(asset: LocalAssetStub.image1, uploadVisibility: UploadVisibility.safetyNet),
      livePhoto: false,
    );
    final timeline = await uploadOne(BackupCandidate(asset: LocalAssetStub.image1), livePhoto: false);

    expect(locked.map(metadataKeys), everyElement(['fork-device-import']));
    expect(locked, hasLength(2));
    expect(metadataKeys(safetyNet.single), isEmpty);
    expect(metadataKeys(timeline.single), isEmpty);
  });

  group('iOS private asset files', () {
    late MockDeviceAssetFileRepository deviceAssetFiles;
    late List<(String, Map<String, String>)> uploads;

    setUp(() {
      deviceAssetFiles = MockDeviceAssetFileRepository();
      sut = ForegroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockBackupRepository,
        mockConnectivityApi,
        mockAssetMediaRepository,
        mockAssetService,
        deviceAssetFiles: deviceAssetFiles,
      );
      when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => null);
      uploads = [];
      when(
        () => mockUploadRepository.uploadFile(
          file: any(named: 'file'),
          originalFileName: any(named: 'originalFileName'),
          fields: any(named: 'fields'),
          cancelToken: any(named: 'cancelToken'),
          onProgress: any(named: 'onProgress'),
          logContext: any(named: 'logContext'),
        ),
      ).thenAnswer((invocation) async {
        uploads.add((
          (invocation.namedArguments[#file] as File).path,
          Map.of(invocation.namedArguments[#fields] as Map<String, String>),
        ));
        return UploadResult.success(remoteAssetId: 'remote-${uploads.length}');
      });
    });

    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('upload: on iOS a hidden photo photo_manager cannot fetch uploads from the native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = LocalAssetStub.image1;
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);
      when(
        () => deviceAssetFiles.getFiles(asset.id),
      ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/IMG_0001.HEIC')));
      final errors = <String>[];

      await sut.uploadSingleAsset(
        asset,
        null,
        callbacks: UploadCallbacks(onError: (_, message) => errors.add(message)),
        uploadVisibility: UploadVisibility.locked,
      );

      expect(errors, isEmpty);
      expect(uploads.map((upload) => upload.$1), ['/export/IMG_0001.HEIC']);
      expect(uploads.single.$2['visibility'], 'locked');
    });

    test('upload: on iOS a hidden live photo sends its native motion part locked, then its still', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = LocalAssetStub.image2;
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);
      when(() => deviceAssetFiles.getFiles(asset.id)).thenAnswer(
        (_) async => DeviceAssetFiles(file: File('/export/IMG_0002.HEIC'), motionFile: File('/export/IMG_0002.MOV')),
      );

      await sut.uploadSingleAsset(
        asset,
        null,
        callbacks: const UploadCallbacks(),
        uploadVisibility: UploadVisibility.locked,
      );

      expect(uploads.map((upload) => upload.$1), ['/export/IMG_0002.MOV', '/export/IMG_0002.HEIC']);
      expect(uploads.map((upload) => upload.$2['visibility']), ['locked', 'locked']);
      expect(uploads.last.$2['livePhotoVideoId'], 'remote-1');
    });

    group('a live photo never loses its motion part', () {
      late List<String> errors;

      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        errors = [];
      });

      Future<void> upload({File? motionFile, UploadResult? motionResult}) async {
        final asset = LocalAssetStub.image1;
        final entity = MockAssetEntity();
        when(() => entity.isLivePhoto).thenReturn(true);
        when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => entity);
        when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
        when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => File('/pm/live.heic'));
        when(() => mockStorageRepository.getMotionFileForAsset(asset)).thenAnswer((_) async => motionFile);
        if (motionResult != null) {
          when(
            () => mockUploadRepository.uploadFile(
              file: any(named: 'file', that: isA<File>().having((file) => file.path, 'path', endsWith('.mov'))),
              originalFileName: any(named: 'originalFileName'),
              fields: any(named: 'fields'),
              cancelToken: any(named: 'cancelToken'),
              onProgress: any(named: 'onProgress'),
              logContext: any(named: 'logContext'),
            ),
          ).thenAnswer((_) async => motionResult);
        }

        await sut.uploadSingleAsset(
          asset,
          null,
          callbacks: UploadCallbacks(onError: (_, message) => errors.add(message)),
        );
      }

      test('a dropped connection during the video keeps the still back for the next run', () async {
        await upload(
          motionFile: File('/pm/live.mov'),
          motionResult: UploadResult.error(errorMessage: 'SocketException'),
        );

        expect(uploads, isEmpty);
        expect(errors, ['SocketException']);
      });

      test('a video the server refuses for good does not cost the still', () async {
        await upload(
          motionFile: File('/pm/live.mov'),
          motionResult: UploadResult.error(statusCode: 413, errorMessage: 'too large'),
        );

        expect(uploads.map((upload) => upload.$1), ['/pm/live.heic']);
      });

      test('a video that cannot be read from the library keeps the still back', () async {
        when(() => deviceAssetFiles.getFiles(any())).thenAnswer((_) async => null);

        await upload();

        expect(uploads, isEmpty);
        expect(errors, hasLength(1));
      });

      test('a video only the native export can read still goes up first', () async {
        when(() => deviceAssetFiles.getFiles(any())).thenAnswer(
          (_) async => DeviceAssetFiles(file: File('/export/live.HEIC'), motionFile: File('/export/live.MOV')),
        );

        await upload();

        expect(uploads.map((upload) => upload.$1), ['/export/live.MOV', '/export/live.HEIC']);
        expect(uploads.last.$2['livePhotoVideoId'], 'remote-1');
        expect(errors, isEmpty);
      });

      test('a live photo whose video no longer exists on the phone uploads as a still', () async {
        when(
          () => deviceAssetFiles.getFiles(any()),
        ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/live.HEIC')));

        await upload();

        expect(uploads.map((upload) => upload.$1), ['/export/live.HEIC']);
        expect(errors, isEmpty);
      });
    });

    test('upload: on iOS a non-picked burst frame always uploads from the native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = LocalAssetStub.image1;
      final entity = MockAssetEntity();
      when(() => entity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => entity);
      when(() => mockStorageRepository.isAssetAvailableLocally(asset.id)).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(asset.id)).thenAnswer((_) async => File('/pm/IMG_0001.HEIC'));
      when(
        () => deviceAssetFiles.getFiles(asset.id),
      ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/IMG_0001.HEIC')));

      await sut.uploadSingleAsset(
        asset,
        null,
        callbacks: const UploadCallbacks(),
        uploadVisibility: UploadVisibility.safetyNet,
      );

      expect(uploads.map((upload) => upload.$1), ['/export/IMG_0001.HEIC']);
      expect(uploads.single.$2['visibility'], 'hidden');
    });

    test('upload: on iOS a timeline asset photo_manager cannot fetch falls back to the native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final asset = LocalAssetStub.image1;
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);
      when(
        () => deviceAssetFiles.getFiles(asset.id),
      ).thenAnswer((_) async => DeviceAssetFiles(file: File('/export/IMG_0001.HEIC')));

      await sut.uploadSingleAsset(asset, null, callbacks: const UploadCallbacks());

      expect(uploads.map((upload) => upload.$1), ['/export/IMG_0001.HEIC']);
      expect(uploads.single.$2.containsKey('visibility'), isFalse);
    });

    test('upload: on Android a missing asset never asks for a native export', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final asset = LocalAssetStub.image1;
      when(() => mockStorageRepository.getAssetEntityForAsset(asset)).thenAnswer((_) async => null);
      final errors = <String>[];

      await sut.uploadSingleAsset(
        asset,
        null,
        callbacks: UploadCallbacks(onError: (_, message) => errors.add(message)),
        uploadVisibility: UploadVisibility.locked,
      );

      expect(errors, hasLength(1));
      expect(uploads, isEmpty);
      verifyNever(() => deviceAssetFiles.getFiles(any()));
    });
  });

  group('private upload failures', () {
    late MockUploadFailureReportApiRepository reportApi;
    final locked = LocalAssetStub.image1;
    final safetyNet = LocalAssetStub.image2;
    final timeline = LocalAssetStub.image1.copyWith(id: 'timeline');

    setUp(() {
      reportApi = MockUploadFailureReportApiRepository();
      when(() => reportApi.report(any(), any())).thenAnswer((_) async {});
      sut = ForegroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockBackupRepository,
        mockConnectivityApi,
        mockAssetMediaRepository,
        mockAssetService,
        failureReports: UploadFailureReportService(reportApi, appVersion: () async => '4.0.0'),
      );
      final mockEntity = MockAssetEntity();
      when(() => mockEntity.isLivePhoto).thenReturn(false);
      when(() => mockStorageRepository.clearCache()).thenAnswer((_) async {});
      when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => mockEntity);
      when(() => mockStorageRepository.isAssetAvailableLocally(any())).thenAnswer((_) async => true);
      when(() => mockStorageRepository.getFileForAsset(any())).thenAnswer((_) async => File('/path/IMG_1.HEIC'));
      when(() => mockAssetMediaRepository.getOriginalFilename(any())).thenAnswer((_) async => 'IMG_1.HEIC');
      when(() => mockConnectivityApi.getCapabilities()).thenAnswer((_) async => [NetworkCapability.unmetered]);
      when(() => mockBackupRepository.getCandidates('user')).thenAnswer(
        (_) async => [
          BackupCandidate(asset: locked, uploadVisibility: UploadVisibility.locked),
          BackupCandidate(asset: safetyNet, uploadVisibility: UploadVisibility.safetyNet),
          BackupCandidate(asset: timeline),
        ],
      );
    });

    void answerUploads(Future<UploadResult> Function(String logContext) answer) {
      when(
        () => mockUploadRepository.uploadFile(
          file: any(named: 'file'),
          originalFileName: any(named: 'originalFileName'),
          fields: any(named: 'fields'),
          cancelToken: any(named: 'cancelToken'),
          onProgress: any(named: 'onProgress'),
          logContext: any(named: 'logContext'),
        ),
      ).thenAnswer((invocation) => answer(invocation.namedArguments[#logContext] as String));
    }

    List<PrivateUploadFailureCounts> sentReports() =>
        verify(() => reportApi.report(captureAny(), '4.0.0')).captured.cast<PrivateUploadFailureCounts>();

    test('check-in: only a finished timeline upload records the time of the last upload', () async {
      var recorded = 0;
      sut = ForegroundUploadService(
        mockUploadRepository,
        mockStorageRepository,
        mockBackupRepository,
        mockConnectivityApi,
        mockAssetMediaRepository,
        mockAssetService,
        onTimelineUpload: () async => recorded += 1,
      );
      answerUploads((logContext) async => UploadResult.success(remoteAssetId: 'remote-$logContext'));

      await sut.uploadCandidates('user', Completer(), useSequentialUpload: true);
      expect(recorded, 1);

      answerUploads((_) async => UploadResult.error(errorMessage: 'ClientException: Connection reset by peer'));
      await sut.uploadCandidates('user', Completer(), useSequentialUpload: true);
      expect(recorded, 1);
    });

    group('a live photo the server holds without its video', () {
      late UploadClaims claims;
      late List<Map<String, String>> sent;
      late List<String> shown;
      final live = LocalAssetStub.image1.copyWith(checksum: 'live');

      Future<void> repair({UploadVisibility visibility = UploadVisibility.timeline, UploadResult? video}) async {
        claims = UploadClaims();
        sent = [];
        shown = [];
        sut = ForegroundUploadService(
          mockUploadRepository,
          mockStorageRepository,
          mockBackupRepository,
          mockConnectivityApi,
          mockAssetMediaRepository,
          mockAssetService,
          claims: claims,
          failureReports: UploadFailureReportService(reportApi, appVersion: () async => '4.0.0'),
        );
        final entity = MockAssetEntity();
        when(() => entity.isLivePhoto).thenReturn(true);
        when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => entity);
        when(() => mockStorageRepository.getMotionFileForAsset(any())).thenAnswer((_) async => File('/path/IMG_1.MOV'));
        when(
          () => mockAssetService.getLocalAsset(live.id),
        ).thenAnswer((_) async => live.copyWith(remoteId: 'still-on-server'));
        when(() => mockBackupRepository.getCandidates('user')).thenAnswer((_) async => []);
        when(
          () => mockBackupRepository.getMissingMotionCandidates('user'),
        ).thenAnswer((_) async => [BackupCandidate(asset: live, uploadVisibility: visibility, addsMotion: true)]);
        when(
          () => mockUploadRepository.uploadFile(
            file: any(named: 'file'),
            originalFileName: any(named: 'originalFileName'),
            fields: any(named: 'fields'),
            cancelToken: any(named: 'cancelToken'),
            onProgress: any(named: 'onProgress'),
            logContext: any(named: 'logContext'),
          ),
        ).thenAnswer((invocation) async {
          sent.add(Map.of(invocation.namedArguments[#fields] as Map<String, String>));
          return sent.length == 1 && video != null
              ? video
              : UploadResult.success(remoteAssetId: 'remote-${sent.length}');
        });

        await sut.uploadCandidates(
          'user',
          Completer(),
          callbacks: UploadCallbacks(
            onSuccess: (id, _) => shown.add(id),
            onError: (id, _) => shown.add(id),
            onProgress: (id, _, _, _) => shown.add(id),
          ),
        );
      }

      test('sends the video, then the still that names it, without touching her counts', () async {
        await repair();

        expect(sent, hasLength(2));
        expect(sent.last['livePhotoVideoId'], 'remote-1');
        expect(shown, isEmpty);
        expect(claims.isAnswered(live.id, live.checksum), isTrue);
        verifyNever(() => mockAssetService.stackEditedUpload(any(), any(), any()));
      });

      test('does not send the still again when the video is refused', () async {
        await repair(video: UploadResult.error(statusCode: 413, errorMessage: 'too large'));

        expect(sent, hasLength(1));
        expect(shown, isEmpty);
        expect(claims.isAnswered(live.id, live.checksum), isTrue);
      });

      test('reports a refused private video to Jake', () async {
        await repair(
          visibility: UploadVisibility.locked,
          video: UploadResult.error(statusCode: 413, errorMessage: 'too large'),
        );

        final report = sentReports().single;
        expect(report.locked, 1);
        expect(report.reasons, {'live photo video refused': 1});
      });
    });

    test('private failures: a private live photo stored without its refused video is reported', () async {
      final entity = MockAssetEntity();
      when(() => entity.isLivePhoto).thenReturn(true);
      when(() => mockStorageRepository.getAssetEntityForAsset(any())).thenAnswer((_) async => entity);
      when(() => mockStorageRepository.getMotionFileForAsset(any())).thenAnswer((_) async => File('/path/IMG_1.MOV'));
      answerUploads(
        (logContext) async => logContext.startsWith('livePhotoVideo')
            ? UploadResult.error(statusCode: 400, errorMessage: 'refused')
            : UploadResult.success(remoteAssetId: 'remote-$logContext'),
      );

      await sut.uploadCandidates('user', Completer());

      final report = sentReports().single;
      expect((report.locked, report.safetyNet), (1, 1));
      expect(report.reasons, {'live photo video refused': 2});
    });

    for (final sequential in [false, true]) {
      test(
        'private failures: a foreground run reports failed private uploads once (sequential: $sequential)',
        () async {
          when(() => mockStorageRepository.getAssetEntityForAsset(safetyNet)).thenAnswer((_) async => null);
          answerUploads((_) async => UploadResult.error(errorMessage: 'ClientException: Connection reset by peer'));

          await sut.uploadCandidates('user', Completer(), useSequentialUpload: sequential);

          final report = sentReports().single;
          expect(report.locked, 1);
          expect(report.safetyNet, 1);
          expect(report.reasons, {'network': 1, 'asset not found': 1});
        },
      );
    }

    test('private failures: uploads cut short by a cancelled run are not reported', () async {
      final cancelToken = Completer<void>();
      answerUploads((logContext) async {
        if (!cancelToken.isCompleted) {
          cancelToken.complete();
        }
        return UploadResult.error(errorMessage: 'ClientException: Connection closed while receiving data');
      });

      await sut.uploadCandidates('user', cancelToken);

      verifyNever(() => reportApi.report(any(), any()));
    });

    test('private failures: a cancelled upload is not reported', () async {
      answerUploads((_) async => UploadResult.cancelled());

      await sut.uploadCandidates('user', Completer());

      verifyNever(() => reportApi.report(any(), any()));
    });

    test('private failures: duplicates the server already has are not reported', () async {
      when(() => mockAssetService.getLocalAsset(locked.id)).thenAnswer((_) async => locked.copyWith(remoteId: 'r'));
      answerUploads((_) async => UploadResult.success(remoteAssetId: 'existing'));

      await sut.uploadCandidates('user', Completer());

      verifyNever(() => reportApi.report(any(), any()));
    });

    test('private failures: a report that cannot be sent does not fail the run', () async {
      when(() => reportApi.report(any(), any())).thenThrow(Exception('offline'));
      answerUploads((_) async => UploadResult.error(statusCode: 500, errorMessage: 'Upload failed with status 500'));

      await expectLater(sut.uploadCandidates('user', Completer()), completes);

      verify(() => reportApi.report(any(), any())).called(1);
    });
  });
}
