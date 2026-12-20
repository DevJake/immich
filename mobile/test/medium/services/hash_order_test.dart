import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/services/hash.service.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/local_asset.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/trashed_local_asset.repository.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:mocktail/mocktail.dart';

import '../../service.mocks.dart';
import '../repository_context.dart';

void main() {
  late MediumRepositoryContext ctx;
  late MockNativeSyncApi nativeSyncApi;
  late List<List<String>> hashCalls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    ctx = MediumRepositoryContext();
    nativeSyncApi = MockNativeSyncApi();
    hashCalls = [];
    when(() => nativeSyncApi.hashAssets(any(), allowNetworkAccess: any(named: 'allowNetworkAccess'))).thenAnswer((
      invocation,
    ) async {
      final ids = invocation.positionalArguments.first as List<String>;
      hashCalls.add(ids);
      return [for (final id in ids) HashResult(assetId: id, hash: 'hash-$id')];
    });
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await ctx.dispose();
  });

  HashService hashService() => HashService(
    localAlbumRepository: LocalAlbumRepository(ctx.db),
    localAssetRepository: LocalAssetRepository(ctx.db),
    trashedLocalAssetRepository: TrashedLocalAssetRepository(ctx.db),
    nativeSyncApi: nativeSyncApi,
    batchSize: 2,
  );

  test('hash: hidden assets are hashed before any other asset in every run', () async {
    await ctx.newLocalAlbum(id: 'recents', backupSelection: BackupSelection.selected, kind: LocalAlbumKind.smart);
    await ctx.newLocalAlbum(id: 'trip', backupSelection: BackupSelection.selected);
    await ctx.newLocalAlbum(id: 'zz-hidden', backupSelection: BackupSelection.selected, kind: LocalAlbumKind.hidden);
    for (final id in ['normal-1', 'normal-2', 'normal-3']) {
      await ctx.newLocalAsset(id: id, checksumOption: const Option.none(), createdAt: DateTime(2025));
      await ctx.newLocalAlbumAsset(albumId: 'recents', assetId: id);
    }
    await ctx.newLocalAsset(id: 'burst-frame', checksumOption: const Option.none(), isSafetyNet: true);
    await ctx.newLocalAlbumAsset(albumId: 'recents', assetId: 'burst-frame');
    await ctx.newLocalAsset(id: 'trip-photo', checksumOption: const Option.none());
    await ctx.newLocalAlbumAsset(albumId: 'trip', assetId: 'trip-photo');
    for (final id in ['secret-1', 'secret-2', 'secret-3']) {
      await ctx.newLocalAsset(id: id, checksumOption: const Option.none(), isHidden: true, createdAt: DateTime(2020));
      await ctx.newLocalAlbumAsset(albumId: 'zz-hidden', assetId: id);
    }

    await hashService().hashAssets();

    final hashed = hashCalls.expand((ids) => ids).toList();
    expect(hashed.take(3), unorderedEquals(['secret-1', 'secret-2', 'secret-3']));
    expect(hashed.skip(3), unorderedEquals(['normal-1', 'normal-2', 'normal-3', 'burst-frame', 'trip-photo']));
  });
}
