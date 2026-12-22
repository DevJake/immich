import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/services/server_hold.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:mocktail/mocktail.dart';

import '../../medium/repository_context.dart';
import '../../repository.mocks.dart';

void main() {
  late MediumRepositoryContext ctx;
  late BackupRepository backupRepository;
  late MockAssetApiRepository assetApi;
  late StoreService store;
  late ServerHoldService sut;
  late DateTime now;
  late String userId;
  late String albumId;
  late Set<String> serverHolds;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await SettingsRepository.ensureInitialized(MediumRepositoryContext().db);
    registerFallbackValue(<String, String>{});
  });

  setUp(() async {
    ctx = MediumRepositoryContext();
    backupRepository = BackupRepository(ctx.db);
    store = await StoreService.create(storeRepository: StoreRepository(ctx.db), listenUpdates: false);
    assetApi = MockAssetApiRepository();
    serverHolds = {};
    when(() => assetApi.findMissing(any())).thenAnswer((invocation) async {
      final checksums = invocation.positionalArguments.first as Map<String, String>;
      return {
        for (final MapEntry(key: id, value: checksum) in checksums.entries)
          if (!serverHolds.contains(checksum)) id,
      };
    });
    now = DateTime.utc(2026, 12, 20, 10);
    sut = ServerHoldService(backupRepository, assetApi, store, now: () => now);
    userId = (await ctx.newUser()).id;
    albumId = (await ctx.newLocalAlbum(backupSelection: BackupSelection.selected)).id;
  });

  tearDown(() async {
    await store.dispose();
    await ctx.dispose();
  });

  Future<String> backedUpPhoto() async {
    final remote = await ctx.newRemoteAsset(ownerId: userId);
    final local = await ctx.newLocalAsset(checksum: remote.checksum);
    await ctx.newLocalAlbumAsset(albumId: albumId, assetId: local.id);
    serverHolds.add(remote.checksum);
    return local.id;
  }

  Future<List<String>> waiting() async => [
    for (final candidate in await backupRepository.getCandidates(userId)) candidate.asset.id,
  ];

  test('a photo the server no longer holds is queued again, and only that one', () async {
    await backedUpPhoto();
    final lost = await backedUpPhoto();
    await backedUpPhoto();
    final lostChecksum = (await (ctx.db.select(
      ctx.db.localAssetEntity,
    )..where((row) => row.id.equals(lost))).getSingle()).checksum;
    serverHolds.remove(lostChecksum);
    expect(await waiting(), isEmpty);

    await sut.recheckDaily(userId);

    expect(await waiting(), [lost]);
  });

  test('photos that are only on the server are left alone', () async {
    final onServerOnly = await ctx.newRemoteAsset(ownerId: userId);

    await sut.recheckDaily(userId);

    expect(
      await (ctx.db.select(ctx.db.remoteAssetEntity)..where((row) => row.id.equals(onServerOnly.id))).get(),
      hasLength(1),
    );
  });

  test('asks once a day, and again at once after a check that failed', () async {
    await backedUpPhoto();
    when(() => assetApi.findMissing(any())).thenThrow(Exception('offline'));
    await sut.recheckDaily(userId);
    when(() => assetApi.findMissing(any())).thenAnswer((_) async => {});
    clearInteractions(assetApi);

    await sut.recheckDaily(userId);
    now = now.add(const Duration(hours: 23));
    await sut.recheckDaily(userId);
    verify(() => assetApi.findMissing(any())).called(1);

    now = now.add(const Duration(hours: 1));
    await sut.recheckDaily(userId);
    verify(() => assetApi.findMissing(any())).called(1);
  });

  test('a check that failed leaves every photo as it was', () async {
    await backedUpPhoto();
    when(() => assetApi.findMissing(any())).thenThrow(Exception('offline'));

    await expectLater(sut.recheck(userId), throwsException);

    expect(await waiting(), isEmpty);
  });
}
