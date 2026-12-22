import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/local_sync.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/trashed_local_asset.repository.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:mocktail/mocktail.dart';

import '../../fixtures/asset.stub.dart';
import '../../infrastructure/repository.mock.dart';
import '../../repository.mocks.dart';
import '../../service.mocks.dart';

void main() {
  late LocalSyncService sut;
  late LocalAlbumRepository mockLocalAlbumRepository;
  late TrashedLocalAssetRepository mockTrashedLocalAssetRepository;
  late AssetMediaRepository mockAssetMediaRepository;
  late MockPermissionRepository mockPermissionRepository;
  late MockNativeSyncApi mockNativeSyncApi;
  late Drift db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    db = Drift(drift.DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db));
  });

  tearDownAll(() async {
    debugDefaultTargetPlatformOverride = null;
    await Store.clear();
    await db.close();
  });

  setUp(() async {
    mockLocalAlbumRepository = MockLocalAlbumRepository();
    mockTrashedLocalAssetRepository = MockTrashedLocalAssetRepository();
    mockAssetMediaRepository = MockAssetMediaRepository();
    mockPermissionRepository = MockPermissionRepository();
    mockNativeSyncApi = MockNativeSyncApi();

    when(() => mockNativeSyncApi.shouldFullSync()).thenAnswer((_) async => false);
    when(() => mockNativeSyncApi.clearSyncCheckpoint()).thenAnswer((_) async {});
    when(() => mockNativeSyncApi.checkpointSync()).thenAnswer((_) async {});
    when(() => mockNativeSyncApi.getMediaChanges()).thenAnswer(
      (_) async => SyncDelta(hasChanges: false, updates: const [], deletes: const [], assetAlbums: const {}),
    );
    when(() => mockNativeSyncApi.getTrashedAssets()).thenAnswer((_) async => {});
    when(() => mockTrashedLocalAssetRepository.processTrashSnapshot(any())).thenAnswer((_) async {});
    when(() => mockTrashedLocalAssetRepository.getToRestore()).thenAnswer((_) async => []);
    when(() => mockTrashedLocalAssetRepository.getToTrash()).thenAnswer((_) async => {});
    when(() => mockTrashedLocalAssetRepository.applyRestoredAssets(any())).thenAnswer((_) async {});
    when(() => mockTrashedLocalAssetRepository.trashLocalAsset(any())).thenAnswer((_) async {});
    when(() => mockAssetMediaRepository.deleteAll(any())).thenAnswer((invocation) async {
      final ids = invocation.positionalArguments.first as List<String>;
      return ids;
    });

    sut = LocalSyncService(
      localAlbumRepository: mockLocalAlbumRepository,
      trashedLocalAssetRepository: mockTrashedLocalAssetRepository,
      assetMediaRepository: mockAssetMediaRepository,
      permissionRepository: mockPermissionRepository,
      nativeSyncApi: mockNativeSyncApi,
    );

    await Store.put(StoreKey.manageLocalMediaAndroid, false);
    when(() => mockPermissionRepository.hasManageMediaPermission()).thenAnswer((_) async => false);
  });

  group('LocalSyncService - syncTrashedAssets gating', () {
    test('invokes syncTrashedAssets when Android flag enabled and permission granted', () async {
      await Store.put(StoreKey.manageLocalMediaAndroid, true);
      when(() => mockPermissionRepository.hasManageMediaPermission()).thenAnswer((_) async => true);

      await sut.sync();

      verify(() => mockNativeSyncApi.getTrashedAssets()).called(1);
      verify(() => mockTrashedLocalAssetRepository.processTrashSnapshot(any())).called(1);
    });

    test('skips syncTrashedAssets when store flag disabled', () async {
      await Store.put(StoreKey.manageLocalMediaAndroid, false);
      when(() => mockPermissionRepository.hasManageMediaPermission()).thenAnswer((_) async => true);

      await sut.sync();

      verifyNever(() => mockNativeSyncApi.getTrashedAssets());
    });

    test('skips syncTrashedAssets when MANAGE_MEDIA permission absent', () async {
      await Store.put(StoreKey.manageLocalMediaAndroid, true);
      when(() => mockPermissionRepository.hasManageMediaPermission()).thenAnswer((_) async => false);

      await sut.sync();

      verifyNever(() => mockNativeSyncApi.getTrashedAssets());
    });

    test('skips syncTrashedAssets on non-Android platforms', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);

      await Store.put(StoreKey.manageLocalMediaAndroid, true);
      when(() => mockPermissionRepository.hasManageMediaPermission()).thenAnswer((_) async => true);

      await sut.sync();

      verifyNever(() => mockNativeSyncApi.getTrashedAssets());
    });
  });

  group('LocalSyncService - syncTrashedAssets behavior', () {
    test('processes trashed snapshot, restores assets, and trashes local files', () async {
      final platformAsset = PlatformAsset(
        id: 'remote-id',
        name: 'remote.jpg',
        type: AssetType.image.index,
        durationMs: 0,
        orientation: 0,
        isFavorite: false,
        playbackStyle: PlatformAssetPlaybackStyle.image,
      );

      final assetsToRestore = [LocalAssetStub.image1];
      when(() => mockTrashedLocalAssetRepository.getToRestore()).thenAnswer((_) async => assetsToRestore);
      final restoredIds = ['image1'];
      when(() => mockAssetMediaRepository.restoreAssetsFromTrash(any())).thenAnswer((invocation) async {
        final Iterable<LocalAsset> requested = invocation.positionalArguments.first as Iterable<LocalAsset>;
        expect(requested, orderedEquals(assetsToRestore));
        return restoredIds;
      });

      final localAssetToTrash = LocalAssetStub.image2.copyWith(id: 'local-trash', checksum: 'checksum-trash');
      when(() => mockTrashedLocalAssetRepository.getToTrash()).thenAnswer(
        (_) async => {
          'album-a': [localAssetToTrash],
        },
      );

      await sut.processTrashedAssets({
        'album-a': [platformAsset],
      });

      final trashedSnapshot =
          verify(() => mockTrashedLocalAssetRepository.processTrashSnapshot(captureAny())).captured.single
              as Iterable<TrashedAsset>;
      expect(trashedSnapshot.length, 1);
      final trashedEntry = trashedSnapshot.single;
      expect(trashedEntry.albumId, 'album-a');
      expect(trashedEntry.asset.id, platformAsset.id);
      expect(trashedEntry.asset.name, platformAsset.name);
      verify(() => mockTrashedLocalAssetRepository.getToTrash()).called(1);

      verify(() => mockAssetMediaRepository.restoreAssetsFromTrash(any())).called(1);
      verify(() => mockTrashedLocalAssetRepository.applyRestoredAssets(restoredIds)).called(1);

      final moveArgs = verify(() => mockAssetMediaRepository.deleteAll(captureAny())).captured.single as List<String>;
      expect(moveArgs, ['local-trash']);
      final trashArgs =
          verify(() => mockTrashedLocalAssetRepository.trashLocalAsset(captureAny())).captured.single
              as Map<String, List<LocalAsset>>;
      expect(trashArgs.keys, ['album-a']);
      expect(trashArgs['album-a'], [localAssetToTrash]);
    });

    test('records only local assets that were moved to device trash', () async {
      final movedAsset = LocalAssetStub.image1.copyWith(id: 'moved-local', checksum: 'checksum-moved');
      final skippedAsset = LocalAssetStub.image2.copyWith(id: 'skipped-local', checksum: 'checksum-skipped');
      when(() => mockTrashedLocalAssetRepository.getToTrash()).thenAnswer(
        (_) async => {
          'album-a': [movedAsset],
          'album-b': [skippedAsset],
        },
      );
      when(() => mockAssetMediaRepository.deleteAll(any())).thenAnswer((_) async => ['moved-local']);

      await sut.processTrashedAssets({});

      final trashArgs =
          verify(() => mockTrashedLocalAssetRepository.trashLocalAsset(captureAny())).captured.single
              as Map<String, List<LocalAsset>>;
      expect(trashArgs.keys, ['album-a']);
      expect(trashArgs['album-a'], [movedAsset]);
    });

    test('does not attempt restore when repository has no assets to restore', () async {
      when(() => mockTrashedLocalAssetRepository.getToRestore()).thenAnswer((_) async => []);

      await sut.processTrashedAssets({});

      final trashedSnapshot =
          verify(() => mockTrashedLocalAssetRepository.processTrashSnapshot(captureAny())).captured.single
              as Iterable<TrashedAsset>;
      expect(trashedSnapshot, isEmpty);
      verifyNever(() => mockAssetMediaRepository.restoreAssetsFromTrash(any()));
      verifyNever(() => mockTrashedLocalAssetRepository.applyRestoredAssets(any()));
    });

    test('does not move local assets when repository finds nothing to trash', () async {
      when(() => mockTrashedLocalAssetRepository.getToTrash()).thenAnswer((_) async => {});

      await sut.processTrashedAssets({});

      verifyNever(() => mockAssetMediaRepository.deleteAll(any()));
      verifyNever(() => mockTrashedLocalAssetRepository.trashLocalAsset(any()));
    });
  });

  group('LocalSyncService - PlatformAsset conversion', () {
    test('toLocalAsset uses correct updatedAt timestamp', () {
      final platformAsset = PlatformAsset(
        id: 'test-id',
        name: 'test.jpg',
        type: AssetType.image.index,
        durationMs: 0,
        orientation: 0,
        isFavorite: false,
        createdAt: 1700000000,
        updatedAt: 1732000000,
        playbackStyle: PlatformAssetPlaybackStyle.image,
      );

      final localAsset = platformAsset.toLocalAsset();

      expect(localAsset.createdAt.millisecondsSinceEpoch ~/ 1000, 1700000000);
      expect(localAsset.updatedAt.millisecondsSinceEpoch ~/ 1000, 1732000000);
      expect(localAsset.updatedAt, isNot(localAsset.createdAt));
    });
  });

  PlatformAsset platformAsset(String id, {bool? isHidden, bool? isSafetyNet}) => PlatformAsset(
    id: id,
    name: '$id.jpg',
    type: 1,
    createdAt: 1700000000,
    updatedAt: 1700000000,
    durationMs: 0,
    orientation: 0,
    isFavorite: false,
    playbackStyle: PlatformAssetPlaybackStyle.image,
    isHidden: isHidden,
    isSafetyNet: isSafetyNet,
  );

  Future<LocalAlbumRepository> useStoredAlbums() async {
    await db.delete(db.localAlbumAssetEntity).go();
    await db.delete(db.localAssetEntity).go();
    await db.delete(db.localAlbumEntity).go();
    final albumRepository = LocalAlbumRepository(db);
    sut = LocalSyncService(
      localAlbumRepository: albumRepository,
      trashedLocalAssetRepository: mockTrashedLocalAssetRepository,
      assetMediaRepository: mockAssetMediaRepository,
      permissionRepository: mockPermissionRepository,
      nativeSyncApi: mockNativeSyncApi,
    );
    when(() => mockNativeSyncApi.checkpointSync()).thenAnswer((_) async {});
    return albumRepository;
  }

  Future<Map<String, LocalAlbum>> storedAlbums(LocalAlbumRepository albumRepository) async => {
    for (final album in await albumRepository.getAll()) album.id: album,
  };

  Future<Map<String, (bool, bool)>> storedPrivacy() async => {
    for (final row in await db.select(db.localAssetEntity).get()) row.id: (row.isHidden, row.isSafetyNet),
  };

  test('backup: every device album is selected for backup with no configuration', () async {
    final albumRepository = await useStoredAlbums();
    await albumRepository.upsert(
      LocalAlbum(id: 'holiday', name: 'Holiday', updatedAt: DateTime.utc(2023), backupSelection: BackupSelection.none),
    );
    when(() => mockNativeSyncApi.getAlbums()).thenAnswer(
      (_) async => [
        PlatformAlbum(isCloud: false, id: 'hidden', name: 'Hidden', assetCount: 1, kind: PlatformAlbumKind.hidden),
        PlatformAlbum(
          assetCount: 0,
          isCloud: false,
          id: 'holiday',
          name: 'Holiday',
          updatedAt: DateTime.utc(2023).millisecondsSinceEpoch ~/ 1000,
        ),
        PlatformAlbum(isCloud: false, id: 'recents', name: 'Recents', assetCount: 2, kind: PlatformAlbumKind.smart),
        PlatformAlbum(id: 'shared', name: 'Shared', isCloud: true, assetCount: 1),
      ],
    );
    when(
      () => mockNativeSyncApi.getAssetsForAlbum('recents'),
    ).thenAnswer((_) async => [platformAsset('photo'), platformAsset('burst-frame', isSafetyNet: true)]);
    when(
      () => mockNativeSyncApi.getAssetsForAlbum('shared'),
    ).thenAnswer((_) async => [platformAsset('shared-photo', isSafetyNet: true)]);
    when(
      () => mockNativeSyncApi.getAssetsForAlbum('hidden'),
    ).thenAnswer((_) async => [platformAsset('secret', isHidden: true)]);

    await sut.sync(full: true);

    final albums = await storedAlbums(albumRepository);
    expect(albums.keys, unorderedEquals(['holiday', 'recents', 'shared', 'hidden']));
    expect(albums.values.map((album) => album.backupSelection), everyElement(BackupSelection.selected));
    expect(albums['recents']!.kind, LocalAlbumKind.smart);
    expect(albums['shared']!.kind, LocalAlbumKind.cloudShared);
    expect(albums['hidden']!.kind, LocalAlbumKind.hidden);
    expect(await storedPrivacy(), {
      'photo': (false, false),
      'burst-frame': (false, true),
      'shared-photo': (false, true),
      'secret': (true, false),
    });
  });

  test('backup: a device album created after install is selected automatically', () async {
    final albumRepository = await useStoredAlbums();
    await albumRepository.upsert(
      LocalAlbum(id: 'recents', name: 'Recents', updatedAt: DateTime.utc(2023), assetCount: 1),
      toUpsert: [platformAsset('photo').toLocalAsset()],
    );
    when(() => mockNativeSyncApi.getMediaChanges()).thenAnswer(
      (_) async => SyncDelta(
        hasChanges: true,
        deletes: const [],
        updates: [platformAsset('trip-photo'), platformAsset('photo', isHidden: true)],
        assetAlbums: const {
          'trip-photo': ['recents', 'trip'],
          'photo': ['recents'],
        },
      ),
    );
    when(() => mockNativeSyncApi.getAlbums()).thenAnswer(
      (_) async => [
        PlatformAlbum(isCloud: false, id: 'recents', name: 'Recents', assetCount: 2, kind: PlatformAlbumKind.smart),
        PlatformAlbum(isCloud: false, id: 'trip', name: 'Trip', assetCount: 1, kind: PlatformAlbumKind.user),
      ],
    );
    when(() => mockNativeSyncApi.getAssetIdsForAlbum('recents')).thenAnswer((_) async => ['photo', 'trip-photo']);
    when(() => mockNativeSyncApi.getAssetIdsForAlbum('trip')).thenAnswer((_) async => ['trip-photo']);

    await sut.sync();

    final albums = await storedAlbums(albumRepository);
    expect(albums['trip']?.backupSelection, BackupSelection.selected);
    expect(albums['trip']?.kind, LocalAlbumKind.user);
    expect(albums['recents']?.backupSelection, BackupSelection.selected);
    expect(await storedPrivacy(), {'photo': (true, false), 'trip-photo': (false, false)});
  });
}
