import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/local_sync.service.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/trashed_local_asset.repository.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';

import '../../infrastructure/repository.mock.dart';
import '../../repository.mocks.dart';
import '../fake_phone_library.dart';
import '../repository_context.dart';

void main() {
  late MediumRepositoryContext ctx;
  late FakePhoneLibrary phone;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    ctx = MediumRepositoryContext();
    phone = FakePhoneLibrary()
      ..addAlbum('favourites', kind: PlatformAlbumKind.smart)
      ..addAlbum('recents', kind: PlatformAlbumKind.smart)
      ..addAlbum('trip')
      ..takePhoto('beach')
      ..takePhoto('dinner');
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await ctx.dispose();
  });

  LocalSyncService sync({Completer<void>? cancellation}) => LocalSyncService(
    localAlbumRepository: LocalAlbumRepository(ctx.db),
    nativeSyncApi: phone,
    trashedLocalAssetRepository: TrashedLocalAssetRepository(ctx.db),
    assetMediaRepository: MockAssetMediaRepository(),
    permissionRepository: MockPermissionRepository(),
    cancellation: cancellation,
  );

  Future<Set<String>> knownPhotos() async =>
      (await ctx.db.managers.localAssetEntity.get()).map((asset) => asset.id).toSet();

  Future<Set<String>> photosIn(String albumId) async =>
      (await LocalAlbumRepository(ctx.db).getAssetIds(albumId)).toSet();

  group('interrupted first scan', () {
    test('photos skipped by a cancelled scan are found by the next sync', () async {
      final cancellation = Completer<void>();
      phone.onReadAlbum = (_) => cancellation.isCompleted ? null : cancellation.complete();
      phone.putInAlbum('favourites', 'beach');

      await sync(cancellation: cancellation).sync(full: true);
      phone.onReadAlbum = null;
      await sync().sync();

      expect(await knownPhotos(), {'beach', 'dinner'});
    });

    test('photos in an album that could not be read are found by the next sync', () async {
      phone.unreadableAlbums.add('recents');

      await sync().sync(full: true);
      phone.unreadableAlbums.clear();
      await sync().sync();

      expect(await knownPhotos(), {'beach', 'dinner'});
    });

    test('a scan that never finished leaves no checkpoint from an earlier one behind', () async {
      await phone.checkpointSync();
      phone.unreadableAlbums.add('recents');

      await sync().sync(full: true);

      expect(phone.hasCheckpoint, isFalse);
    });

    test('a scan that finished is not repeated', () async {
      await sync().sync(full: true);

      expect(phone.hasCheckpoint, isTrue);
    });
  });
}
