import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/local_album.service.dart';
import 'package:immich_mobile/domain/services/local_sync.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/timeline.repository.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mocktail/mocktail.dart';

import '../../infrastructure/repository.mock.dart';
import '../../repository.mocks.dart';
import '../../service.mocks.dart';

const _userId = 'user-1';

PlatformAsset _platformAsset(String id, {bool isHidden = false, bool isSafetyNet = false, int day = 1}) =>
    PlatformAsset(
      id: id,
      name: '$id.jpg',
      type: 1,
      createdAt: DateTime.utc(2024, 3, day, 12).millisecondsSinceEpoch ~/ 1000,
      updatedAt: DateTime.utc(2024, 3, day, 12).millisecondsSinceEpoch ~/ 1000,
      durationMs: 0,
      orientation: 0,
      isFavorite: false,
      playbackStyle: PlatformAssetPlaybackStyle.image,
      isHidden: isHidden,
      isSafetyNet: isSafetyNet,
    );

void main() {
  late Drift storeDb;
  late Drift db;
  late MockNativeSyncApi nativeSyncApi;
  late LocalSyncService localSync;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await initializeDateFormatting();
    storeDb = Drift(drift.DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(storeDb));
    await Store.put(StoreKey.manageLocalMediaAndroid, false);
  });

  tearDownAll(() async {
    debugDefaultTargetPlatformOverride = null;
    await Store.clear();
    await storeDb.close();
  });

  setUp(() async {
    db = Drift(drift.DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    nativeSyncApi = MockNativeSyncApi();
    final trashed = MockTrashedLocalAssetRepository();
    final permissions = MockPermissionRepository();
    when(() => permissions.hasManageMediaPermission()).thenAnswer((_) async => false);
    when(() => nativeSyncApi.checkpointSync()).thenAnswer((_) async {});
    when(() => nativeSyncApi.clearSyncCheckpoint()).thenAnswer((_) async {});
    when(() => nativeSyncApi.getAlbums()).thenAnswer(
      (_) async => [
        PlatformAlbum(id: 'hidden', name: 'Hidden', isCloud: false, assetCount: 1, kind: PlatformAlbumKind.hidden),
        PlatformAlbum(id: 'recents', name: 'Recents', isCloud: false, assetCount: 3, kind: PlatformAlbumKind.smart),
        PlatformAlbum(id: 'trip', name: 'Trip', isCloud: false, assetCount: 2, kind: PlatformAlbumKind.user),
      ],
    );
    when(() => nativeSyncApi.getAssetsForAlbum('recents')).thenAnswer(
      (_) async => [
        _platformAsset('normal', day: 2),
        _platformAsset('burst-frame', isSafetyNet: true, day: 3),
        _platformAsset('trip-photo', day: 4),
      ],
    );
    when(
      () => nativeSyncApi.getAssetsForAlbum('hidden'),
    ).thenAnswer((_) async => [_platformAsset('secret', isHidden: true, day: 5)]);
    when(() => nativeSyncApi.getAssetsForAlbum('trip')).thenAnswer(
      (_) async => [_platformAsset('trip-photo', day: 4), _platformAsset('trip-burst', isSafetyNet: true, day: 6)],
    );
    localSync = LocalSyncService(
      localAlbumRepository: LocalAlbumRepository(db),
      trashedLocalAssetRepository: trashed,
      assetMediaRepository: MockAssetMediaRepository(),
      permissionRepository: permissions,
      nativeSyncApi: nativeSyncApi,
    );
    await localSync.sync(full: true);
  });

  tearDown(() async {
    await db.close();
  });

  Future<List<String>> assetIds(TimelineQuery query) async =>
      (await query.assetSource(0, 100)).map((asset) => (asset as LocalAsset).id).toList();

  Future<int> bucketTotal(TimelineQuery query) async =>
      (await query.bucketSource().first).fold<int>(0, (total, bucket) => total + bucket.assetCount);

  test('privacy: hidden and non-picked burst assets never show in the main timeline', () async {
    final timeline = TimelineRepository(db).main([_userId], GroupAssetsBy.day);

    expect(await assetIds(timeline), unorderedEquals(['normal', 'trip-photo']));
    expect(await bucketTotal(timeline), 2);
  });

  test('privacy: the device album list hides the Hidden album and counts no private assets', () async {
    final container = ProviderContainer(overrides: [driftProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    final subscription = container.listen(localAlbumProvider, (_, _) {});
    addTearDown(subscription.close);

    final albums = await container.read(localAlbumProvider.future);
    final pickerAlbums = await LocalAlbumService(LocalAlbumRepository(db)).getAll();

    for (final listed in [albums, pickerAlbums]) {
      expect(listed.map((album) => album.kind), isNot(contains(LocalAlbumKind.hidden)));
      expect({for (final album in listed) album.name: album.assetCount}, {'Recents': 2, 'Trip': 1});
    }
  });

  test('privacy: Recents and every album view show no hidden or non-picked burst assets', () async {
    final repository = TimelineRepository(db);

    for (final groupBy in [GroupAssetsBy.day, GroupAssetsBy.none]) {
      final recents = repository.localAlbum('recents', groupBy);
      expect(await assetIds(recents), ['trip-photo', 'normal']);
      expect(await bucketTotal(recents), 2);

      final trip = repository.localAlbum('trip', groupBy);
      expect(await assetIds(trip), ['trip-photo']);
      expect(await bucketTotal(trip), 1);

      final hidden = repository.localAlbum('hidden', groupBy);
      expect(await assetIds(hidden), isEmpty);
      expect(await bucketTotal(hidden), 0);
    }
  });

  test('privacy: an album thumbnail is never a hidden or non-picked burst asset', () async {
    final service = LocalAlbumService(LocalAlbumRepository(db));

    expect((await service.getThumbnail('trip'))?.id, 'trip-photo');
    expect(await service.getThumbnail('hidden'), isNull);
  });
}
