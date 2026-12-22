import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/table/local/album.drift.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/album_mirror_policy.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/sync_linked_album.service.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/remote_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/remote_asset.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/repositories/album_api_repository.dart';
import 'package:mocktail/mocktail.dart';

import '../../infrastructure/repository.mock.dart';
import '../../medium/repository_context.dart';
import '../../service.mocks.dart';
import '../../unit/factories/remote_album_factory.dart';
import '../../unit/factories/user_factory.dart';

void main() {
  ProviderContainer rootContainer() {
    final drift = MockDrift();
    when(() => drift.localAlbumRepository).thenReturn(MockLocalAlbumRepository());
    when(() => drift.remoteAlbumRepository).thenReturn(MockRemoteAlbumRepository());
    when(() => drift.remoteAssetRepository).thenReturn(MockRemoteAssetRepository());
    final container = ProviderContainer(
      overrides: [
        driftProvider.overrideWithValue(drift),
        albumApiRepositoryProvider.overrideWithValue(MockAlbumApiRepository()),
        storeServiceProvider.overrideWithValue(MockStoreService()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('builds on the root isolate without a cancellationProvider override', () {
    final container = rootContainer();

    expect(() => container.read(syncLinkedAlbumServiceProvider), returnsNormally);
    expect(container.read(syncLinkedAlbumServiceProvider), isA<SyncLinkedAlbumService>());
  });

  test('manageLinkedAlbums runs from the UI without a cancellation signal', () {
    final service = rootContainer().read(syncLinkedAlbumServiceProvider);

    expect(service.manageLinkedAlbums(const [], 'user-1'), completes);
  });

  const userId = 'user-1';
  late MediumRepositoryContext ctx;
  late MockAlbumApiRepository albumApi;
  late SyncLinkedAlbumService service;

  setUpAll(() {
    registerFallbackValue(UserFactory.createDto());
    registerFallbackValue(<String>[]);
  });

  String? refusedAlbumName;

  setUp(() async {
    ctx = MediumRepositoryContext();
    addTearDown(ctx.dispose);
    await ctx.newUser(id: userId);

    albumApi = MockAlbumApiRepository();
    refusedAlbumName = null;
    when(() => albumApi.createDriftAlbum(any(), any(), assetIds: any(named: 'assetIds'))).thenAnswer((
      invocation,
    ) async {
      final name = invocation.positionalArguments[0] as String;
      if (name == refusedAlbumName) {
        throw Exception('Bad request');
      }
      return RemoteAlbumFactory.create(name: name, ownerId: userId);
    });
    when(() => albumApi.addAssets(any(), any(), abortTrigger: any(named: 'abortTrigger'))).thenAnswer(
      (invocation) async =>
          (added: (invocation.positionalArguments[1] as Iterable<String>).toList(), failed: <String>[]),
    );

    final store = MockStoreService();
    when(() => store.get(StoreKey.currentUser)).thenReturn(UserFactory.createDto(id: userId));

    service = SyncLinkedAlbumService(
      LocalAlbumRepository(ctx.db),
      RemoteAlbumRepository(ctx.db),
      RemoteAssetRepository(ctx.db),
      albumApi,
      store,
    );
  });

  Future<void> newDeviceAlbum(String id, String name, LocalAlbumKind kind, {String? linkedRemoteAlbumId}) {
    return ctx.db
        .into(ctx.db.localAlbumEntity)
        .insert(
          LocalAlbumEntityCompanion(
            id: Value(id),
            name: Value(name),
            updatedAt: Value(DateTime(2026)),
            backupSelection: const Value(BackupSelection.none),
            kind: Value(kind),
            linkedRemoteAlbumId: Value(linkedRemoteAlbumId),
          ),
        );
  }

  Future<String?> linkOf(String localAlbumId) async {
    final row = await (ctx.db.select(
      ctx.db.localAlbumEntity,
    )..where((album) => album.id.equals(localAlbumId))).getSingle();
    return row.linkedRemoteAlbumId;
  }

  List<String> createdAlbumNames() => verify(
    () => albumApi.createDriftAlbum(captureAny(), any(), assetIds: any(named: 'assetIds')),
  ).captured.cast<String>();

  test('albums: each user album is mirrored as an Immich album without configuration', () async {
    await newDeviceAlbum('local-holiday', 'Holiday', LocalAlbumKind.user);
    await newDeviceAlbum('local-dogs', 'Dogs', LocalAlbumKind.user);

    await service.syncLinkedAlbums(userId);

    expect(createdAlbumNames(), unorderedEquals(['Holiday', 'Dogs']));
    expect(await linkOf('local-holiday'), isNotNull);
    expect(await linkOf('local-dogs'), isNotNull);
    final remoteHoliday = await RemoteAlbumRepository(ctx.db).getByName('Holiday', userId);
    expect(await linkOf('local-holiday'), remoteHoliday!.id);
  });

  test('albums: one album the server refuses does not hold back the others', () async {
    final names = ['Birthday', 'Holiday', 'Dogs', 'Family'];
    for (final name in names) {
      await newDeviceAlbum('local-$name', name, LocalAlbumKind.user);
    }
    refusedAlbumName = 'Birthday';

    await service.syncLinkedAlbums(userId);

    expect([for (final name in names) await linkOf('local-$name') != null], [false, true, true, true]);
  });

  test('albums: smart albums, cloud-shared albums and Hidden are never mirrored', () async {
    const policy = AlbumMirrorPolicy();
    LocalAlbum albumOf(LocalAlbumKind kind) =>
        LocalAlbum(id: kind.name, name: kind.name, updatedAt: DateTime(2026), kind: kind);
    expect(policy.shouldMirror(albumOf(LocalAlbumKind.user)), isTrue);
    expect(policy.shouldMirror(albumOf(LocalAlbumKind.smart)), isFalse);
    expect(policy.shouldMirror(albumOf(LocalAlbumKind.cloudShared)), isFalse);
    expect(policy.shouldMirror(albumOf(LocalAlbumKind.hidden)), isFalse);

    await newDeviceAlbum('local-recents', 'Recents', LocalAlbumKind.smart);
    await newDeviceAlbum('local-shared', 'Family Shared', LocalAlbumKind.cloudShared);
    await newDeviceAlbum('local-hidden', 'Hidden', LocalAlbumKind.hidden);

    await service.syncLinkedAlbums(userId);
    await service.manageLinkedAlbums(await LocalAlbumRepository(ctx.db).getAll(), userId);

    verifyNever(() => albumApi.createDriftAlbum(any(), any(), assetIds: any(named: 'assetIds')));
    expect(await linkOf('local-recents'), isNull);
    expect(await linkOf('local-shared'), isNull);
    expect(await linkOf('local-hidden'), isNull);
  });

  test('albums: locked and safety-net assets are never added to a mirrored album', () async {
    final remoteAlbum = await ctx.newRemoteAlbum(name: 'Holiday', ownerId: userId);
    await newDeviceAlbum('local-holiday', 'Holiday', LocalAlbumKind.user, linkedRemoteAlbumId: remoteAlbum.id);

    final visibilities = {
      'timeline': AssetVisibility.timeline,
      'locked': AssetVisibility.locked,
      'safety-net': AssetVisibility.hidden,
    };
    for (final MapEntry(key: name, value: visibility) in visibilities.entries) {
      final local = await ctx.newLocalAsset(id: 'local-$name', checksum: 'checksum-$name');
      await ctx.newLocalAlbumAsset(albumId: 'local-holiday', assetId: local.id);
      await ctx.newRemoteAsset(id: 'remote-$name', checksum: 'checksum-$name', ownerId: userId, visibility: visibility);
    }

    await service.syncLinkedAlbums(userId);

    final sent = verify(
      () => albumApi.addAssets(remoteAlbum.id, captureAny(), abortTrigger: any(named: 'abortTrigger')),
    ).captured.expand((ids) => ids as Iterable<String>).toList();
    expect(sent, ['remote-timeline']);
  });

  test('albums: archived assets are added to a mirrored album, locked, hidden and trashed ones never', () async {
    final remoteAlbum = await ctx.newRemoteAlbum(name: 'Holiday', ownerId: userId);
    await newDeviceAlbum('local-holiday', 'Holiday', LocalAlbumKind.user, linkedRemoteAlbumId: remoteAlbum.id);

    final visibilities = {
      'timeline': AssetVisibility.timeline,
      'archive': AssetVisibility.archive,
      'locked': AssetVisibility.locked,
      'hidden': AssetVisibility.hidden,
    };
    for (final MapEntry(key: name, value: visibility) in visibilities.entries) {
      final local = await ctx.newLocalAsset(id: 'local-$name', checksum: 'checksum-$name');
      await ctx.newLocalAlbumAsset(albumId: 'local-holiday', assetId: local.id);
      await ctx.newRemoteAsset(id: 'remote-$name', checksum: 'checksum-$name', ownerId: userId, visibility: visibility);
    }
    final trashed = await ctx.newLocalAsset(id: 'local-trashed', checksum: 'checksum-trashed');
    await ctx.newLocalAlbumAsset(albumId: 'local-holiday', assetId: trashed.id);
    await ctx.newRemoteAsset(
      id: 'remote-trashed',
      checksum: 'checksum-trashed',
      ownerId: userId,
      deletedAt: DateTime(2026),
    );

    await service.syncLinkedAlbums(userId);

    final sent = verify(
      () => albumApi.addAssets(remoteAlbum.id, captureAny(), abortTrigger: any(named: 'abortTrigger')),
    ).captured.expand((ids) => ids as Iterable<String>).toList();
    expect(sent, unorderedEquals(['remote-timeline', 'remote-archive']));
  });

  test('albums: a new user album is mirrored on the next sync', () async {
    await newDeviceAlbum('local-holiday', 'Holiday', LocalAlbumKind.user);
    await service.syncLinkedAlbums(userId);
    expect(createdAlbumNames(), ['Holiday']);

    await newDeviceAlbum('local-wedding', 'Wedding', LocalAlbumKind.user);
    await service.syncLinkedAlbums(userId);

    expect(createdAlbumNames(), ['Wedding']);
    expect(await linkOf('local-wedding'), isNotNull);
  });
}
