import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/infrastructure/repositories/local_asset.repository.dart';
import 'package:immich_mobile/utils/option.dart';

import '../repository_context.dart';

void main() {
  late MediumRepositoryContext ctx;
  late LocalAssetRepository sut;

  setUp(() {
    ctx = MediumRepositoryContext();
    sut = LocalAssetRepository(ctx.db);
  });

  tearDown(() async {
    await ctx.dispose();
  });

  group('get', () {
    late String userId;

    setUp(() async {
      final user = await ctx.newUser();
      userId = user.id;
      await ctx.newAuthUser(id: userId);
    });

    test('allows the same checksum to exist for multiple owners (#29973)', () async {
      const checksum = 'some-shared-checksum';
      final mine = await ctx.newRemoteAsset(ownerId: userId, checksum: checksum);
      final partner = await ctx.newUser();
      await ctx.newRemoteAsset(ownerId: partner.id, checksum: checksum);
      final local = await ctx.newLocalAsset(checksum: checksum);

      final result = await sut.get(local.id);

      expect(result, isNotNull);
      expect(result!.id, local.id);
      expect(result.remoteId, mine.id);
    });

    test('reports local-only when only a partner has a remote copy (#29973)', () async {
      const checksum = 'partner-only';
      final partner = await ctx.newUser();
      await ctx.newRemoteAsset(ownerId: partner.id, checksum: checksum);
      final local = await ctx.newLocalAsset(checksum: checksum);

      final result = await sut.get(local.id);

      expect(result, isNotNull);
      expect(result!.remoteId, isNull);
      expect(result.storage, AssetState.local);
    });

    test('allows the current user to have access to multiple remote rows for one checksum (#29973)', () async {
      const checksum = 'multi-library';
      final partner = await ctx.newUser();
      await ctx.newRemoteAsset(ownerId: partner.id, checksum: checksum);
      await ctx.newRemoteAsset(ownerId: userId, checksum: checksum);
      final local = await ctx.newLocalAsset(checksum: checksum);

      final result = await sut.get(local.id);

      expect(result, isNotNull);
      expect(result!.id, local.id);
      expect(result.remoteId, isNotNull);
    });

    test('attaches remoteId to local asset automatically in simple scenarios', () async {
      const checksum = 'simple';
      final remote = await ctx.newRemoteAsset(ownerId: userId, checksum: checksum);
      final local = await ctx.newLocalAsset(checksum: checksum);

      final result = await sut.get(local.id);

      expect(result, isNotNull);
      expect(result!.remoteId, remote.id);
      expect(result.storage, AssetState.merged);
    });
  });

  group('getRemovalCandidates', () {
    final cutoffDate = DateTime(2024, 1, 1);
    final beforeCutoff = DateTime(2023, 12, 31);
    final afterCutoff = DateTime(2024, 1, 2);
    late String userId;

    setUp(() async {
      final user = await ctx.newUser();
      userId = user.id;
    });

    test('returns only assets that match all criteria', () async {
      final otherUser = await ctx.newUser();

      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final includedAsset = await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);

      await ctx.newLocalAsset(createdAt: beforeCutoff);

      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: afterCutoff);

      final otherRemoteAsset = await ctx.newRemoteAsset(ownerId: otherUser.id);
      await ctx.newLocalAsset(checksum: otherRemoteAsset.checksum, createdAt: beforeCutoff);

      final deletedAsset = await ctx.newRemoteAsset(ownerId: userId, deletedAt: DateTime(2024, 1, 1));
      await ctx.newLocalAsset(checksum: deletedAsset.checksum, createdAt: beforeCutoff);

      final favoriteAsset = await ctx.newRemoteAsset(ownerId: userId, isFavorite: true);
      await ctx.newLocalAsset(checksum: favoriteAsset.checksum, createdAt: beforeCutoff, isFavorite: true);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepFavorites: true);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, includedAsset.id);
    });

    test('keeps a live photo on the phone until the server holds its video too', () async {
      final stillOnly = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: stillOnly.checksum, createdAt: beforeCutoff, playbackStyle: .livePhoto);
      final motion = await ctx.newRemoteAsset(ownerId: userId, type: .video, visibility: .hidden);
      final complete = await ctx.newRemoteAsset(ownerId: userId, livePhotoVideoId: motion.id);
      final backedUp = await ctx.newLocalAsset(
        checksum: complete.checksum,
        createdAt: beforeCutoff,
        playbackStyle: .livePhoto,
      );

      final result = await sut.getRemovalCandidates(userId, cutoffDate);

      expect(result.assets.map((asset) => asset.id), [backedUp.id]);
    });

    test('never offers photos hidden on the phone or unpicked burst frames', () async {
      final locked = await ctx.newRemoteAsset(ownerId: userId, visibility: .locked);
      await ctx.newLocalAsset(checksum: locked.checksum, createdAt: beforeCutoff, isHidden: true);
      final safetyNet = await ctx.newRemoteAsset(ownerId: userId, visibility: .hidden);
      await ctx.newLocalAsset(checksum: safetyNet.checksum, createdAt: beforeCutoff, isSafetyNet: true);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);

      expect(result.assets, isEmpty);
    });

    test('includes favorites when keepFavorites is false', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final favoriteAsset = await ctx.newLocalAsset(
        checksum: remoteAsset.checksum,
        createdAt: beforeCutoff,
        isFavorite: true,
      );

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepFavorites: false);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, favoriteAsset.id);
      expect(result.assets.first.isFavorite, true);
    });

    test('excludes asset when both local and remote are favorites', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId, isFavorite: true);
      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff, isFavorite: true);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepFavorites: true);
      expect(result.assets, isEmpty);
    });

    test('excludes asset when only local is favorite', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff, isFavorite: true);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepFavorites: true);
      expect(result.assets, isEmpty);
    });

    test('excludes asset when only remote is favorite', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId, isFavorite: true);
      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepFavorites: true);
      expect(result.assets, isEmpty);
    });

    test('includes asset when neither local nor remote is favorite', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final localAsset = await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepFavorites: true);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, localAsset.id);
    });

    test('keepMediaType photosOnly returns only videos for deletion', () async {
      final photoAsset = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: photoAsset.checksum, createdAt: beforeCutoff);

      final videoRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final videoLocalAsset = await ctx.newLocalAsset(
        checksum: videoRemoteAsset.checksum,
        createdAt: beforeCutoff,
        type: AssetType.video,
      );

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepMediaType: AssetKeepType.photosOnly);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, videoLocalAsset.id);
      expect(result.assets.first.type, AssetType.video);
    });

    test('keepMediaType videosOnly returns only photos for deletion', () async {
      final photoRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final photoAsset = await ctx.newLocalAsset(checksum: photoRemoteAsset.checksum, createdAt: beforeCutoff);

      final videoRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: videoRemoteAsset.checksum, createdAt: beforeCutoff, type: AssetType.video);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepMediaType: AssetKeepType.videosOnly);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, photoAsset.id);
      expect(result.assets.first.type, AssetType.image);
    });

    test('returns both photos and videos with keepMediaType.all', () async {
      final photoRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final photoAsset = await ctx.newLocalAsset(checksum: photoRemoteAsset.checksum, createdAt: beforeCutoff);

      final videoRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final videoAsset = await ctx.newLocalAsset(
        checksum: videoRemoteAsset.checksum,
        createdAt: beforeCutoff,
        type: AssetType.video,
      );

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepMediaType: AssetKeepType.none);
      expect(result.assets.length, 2);
      final ids = result.assets.map((a) => a.id).toSet();
      expect(ids, containsAll([photoAsset.id, videoAsset.id]));
    });

    test('excludes assets in iOS shared albums', () async {
      final regularAlbum = await ctx.newLocalAlbum();

      final sharedAlbum = await ctx.newLocalAlbum(isIosSharedAlbum: true);

      final regularRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final regularAsset = await ctx.newLocalAsset(checksum: regularRemoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: regularAlbum.id, assetId: regularAsset.id);

      final sharedRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final sharedAsset = await ctx.newLocalAsset(checksum: sharedRemoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: sharedAlbum.id, assetId: sharedAsset.id);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, regularAsset.id);
    });

    test('includes assets at exact cutoff date', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final localAsset = await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: cutoffDate);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, localAsset.id);
    });

    test('returns empty list when no assets match criteria', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: afterCutoff);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets, isEmpty);
    });

    test('handles multiple assets with same checksum', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets.length, 2);
      expect(result.assets.map((a) => a.checksum).toSet(), equals({remoteAsset.checksum}));
    });

    test('includes assets not in any album', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final localAsset = await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets.length, 1);
      expect(result.assets.first.id, localAsset.id);
    });

    test('excludes asset that is in both regular and iOS shared album', () async {
      final regularAlbum = await ctx.newLocalAlbum();

      final sharedAlbum = await ctx.newLocalAlbum(isIosSharedAlbum: true);

      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final localAsset = await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: regularAlbum.id, assetId: localAsset.id);
      await ctx.newLocalAlbumAsset(albumId: sharedAlbum.id, assetId: localAsset.id);

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets, isEmpty);
    });

    test('excludes assets with null checksum (not backed up)', () async {
      await ctx.newLocalAsset(checksumOption: const Option.none());

      final result = await sut.getRemovalCandidates(userId, cutoffDate);
      expect(result.assets, isEmpty);
    });

    test('excludes assets in user-excluded albums', () async {
      final includeAlbum = await ctx.newLocalAlbum();
      final excludeAlbum = await ctx.newLocalAlbum();

      final includedRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final includedAsset = await ctx.newLocalAsset(checksum: includedRemoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: includeAlbum.id, assetId: includedAsset.id);

      final excludedRemoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final excludedAsset = await ctx.newLocalAsset(checksum: excludedRemoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: excludeAlbum.id, assetId: excludedAsset.id);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepAlbumIds: {excludeAlbum.id});

      expect(result.assets.length, 1);
      expect(result.assets.first.id, includedAsset.id);
    });

    test('excludes assets that are in any of multiple excluded albums', () async {
      final album1 = await ctx.newLocalAlbum();
      final album2 = await ctx.newLocalAlbum();
      final album3 = await ctx.newLocalAlbum();

      final remote1 = await ctx.newRemoteAsset(ownerId: userId);
      final local1 = await ctx.newLocalAsset(checksum: remote1.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: album1.id, assetId: local1.id);

      final remote2 = await ctx.newRemoteAsset(ownerId: userId);
      final local2 = await ctx.newLocalAsset(checksum: remote2.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: album2.id, assetId: local2.id);

      final remote3 = await ctx.newRemoteAsset(ownerId: userId);
      final local3 = await ctx.newLocalAsset(checksum: remote3.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: album3.id, assetId: local3.id);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepAlbumIds: {album1.id, album2.id});
      expect(result.assets.length, 1);
      expect(result.assets.first.id, local3.id);
    });

    test('excludes asset that is in both excluded and non-excluded album', () async {
      final includedAlbum = await ctx.newLocalAlbum();
      final excludedAlbum = await ctx.newLocalAlbum();

      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final localAsset = await ctx.newLocalAsset(checksum: remoteAsset.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: includedAlbum.id, assetId: localAsset.id);
      await ctx.newLocalAlbumAsset(albumId: excludedAlbum.id, assetId: localAsset.id);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepAlbumIds: {excludedAlbum.id});
      expect(result.assets, isEmpty);
    });

    test('includes all assets when excludedAlbumIds is empty', () async {
      final album1 = await ctx.newLocalAlbum();

      final remote1 = await ctx.newRemoteAsset(ownerId: userId);
      final local1 = await ctx.newLocalAsset(checksum: remote1.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: album1.id, assetId: local1.id);

      final remote2 = await ctx.newRemoteAsset(ownerId: userId);
      await ctx.newLocalAsset(checksum: remote2.checksum, createdAt: beforeCutoff);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepAlbumIds: {});
      expect(result.assets.length, 2);
    });

    test('excludes asset not in any album when album is excluded', () async {
      final excludedAlbum = await ctx.newLocalAlbum();

      final noAlbumRemote = await ctx.newRemoteAsset(ownerId: userId);
      final noAlbumAsset = await ctx.newLocalAsset(checksum: noAlbumRemote.checksum, createdAt: beforeCutoff);

      final excludedRemote = await ctx.newRemoteAsset(ownerId: userId);
      final excludedAsset = await ctx.newLocalAsset(checksum: excludedRemote.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: excludedAlbum.id, assetId: excludedAsset.id);

      final result = await sut.getRemovalCandidates(userId, cutoffDate, keepAlbumIds: {excludedAlbum.id});
      expect(result.assets.length, 1);
      expect(result.assets.first.id, noAlbumAsset.id);
    });

    test('combines excludedAlbumIds with keepMediaType correctly', () async {
      final excludedAlbum = await ctx.newLocalAlbum();
      final regularAlbum = await ctx.newLocalAlbum();

      final photoExcludedRemote = await ctx.newRemoteAsset(ownerId: userId);
      final photoExcludedAsset = await ctx.newLocalAsset(
        checksum: photoExcludedRemote.checksum,
        createdAt: beforeCutoff,
      );
      await ctx.newLocalAlbumAsset(albumId: excludedAlbum.id, assetId: photoExcludedAsset.id);

      final videoRemote = await ctx.newRemoteAsset(ownerId: userId);
      final videoAsset = await ctx.newLocalAsset(
        checksum: videoRemote.checksum,
        createdAt: beforeCutoff,
        type: AssetType.video,
      );
      await ctx.newLocalAlbumAsset(albumId: regularAlbum.id, assetId: videoAsset.id);

      final photoRegularRemote = await ctx.newRemoteAsset(ownerId: userId);
      final photoRegularAsset = await ctx.newLocalAsset(checksum: photoRegularRemote.checksum, createdAt: beforeCutoff);
      await ctx.newLocalAlbumAsset(albumId: regularAlbum.id, assetId: photoRegularAsset.id);

      final result = await sut.getRemovalCandidates(
        userId,
        cutoffDate,
        keepMediaType: AssetKeepType.photosOnly,
        keepAlbumIds: {excludedAlbum.id},
      );

      expect(result.assets.length, 1);
      expect(result.assets.first.id, videoAsset.id);
    });
  });

  group('reconcileHashesFromCloudId', () {
    late String userId;

    setUp(() async {
      final user = await ctx.newUser();
      userId = user.id;
    });

    test('updates local asset checksum when all metadata matches', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final remoteCloudAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id);
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: remoteCloudAsset.cloudId,
        createdAt: remoteCloudAsset.createdAt,
        adjustmentTime: remoteCloudAsset.adjustmentTime,
        latitude: remoteCloudAsset.latitude,
        longitude: remoteCloudAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, remoteAsset.checksum);
    });

    test('does not update when local asset already has checksum', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final remoteCloudAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id);

      final localAsset = await ctx.newLocalAsset(
        checksum: 'existing',
        iCloudId: remoteCloudAsset.cloudId,
        createdAt: remoteCloudAsset.createdAt,
        adjustmentTime: remoteCloudAsset.adjustmentTime,
        latitude: remoteCloudAsset.latitude,
        longitude: remoteCloudAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, 'existing');
    });

    test('does not update when adjustment_time does not match', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id, adjustmentTime: DateTime(2024, 1, 12));
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: cloudIdAsset.cloudId,
        createdAt: cloudIdAsset.createdAt,
        adjustmentTime: DateTime(2026, 1, 12),
        latitude: cloudIdAsset.latitude,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('does not update when latitude does not match', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id, latitude: const Option.none());
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: cloudIdAsset.cloudId,
        createdAt: cloudIdAsset.createdAt,
        adjustmentTime: cloudIdAsset.adjustmentTime,
        latitude: 40.7128,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('does not update when longitude does not match', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id, longitude: .fromNullable(-74.006));
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: cloudIdAsset.cloudId,
        createdAt: cloudIdAsset.createdAt,
        adjustmentTime: cloudIdAsset.adjustmentTime,
        latitude: cloudIdAsset.latitude,
        longitude: 0.0,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('does not update when createdAt does not match', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id, createdAt: DateTime(2024, 1, 5));
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: cloudIdAsset.cloudId,
        createdAt: DateTime(2024, 6, 1),
        adjustmentTime: cloudIdAsset.adjustmentTime,
        latitude: cloudIdAsset.latitude,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('does not update when iCloudId is null', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id);
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const .none(),
        iCloudIdOption: const .none(),
        createdAt: cloudIdAsset.createdAt,
        adjustmentTime: cloudIdAsset.adjustmentTime,
        latitude: cloudIdAsset.latitude,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('does not update when cloudId does not match iCloudId', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id);
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: 'different-cloud-id',
        createdAt: cloudIdAsset.createdAt,
        adjustmentTime: cloudIdAsset.adjustmentTime,
        latitude: cloudIdAsset.latitude,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('handles partial null metadata fields matching correctly', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(
        id: remoteAsset.id,
        adjustmentTimeOption: const Option.none(),
      );
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: cloudIdAsset.cloudId,
        createdAt: cloudIdAsset.createdAt,
        adjustmentTimeOption: const Option.none(),
        latitude: cloudIdAsset.latitude,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, remoteAsset.checksum);
    });

    test('does not update when one has null and other has value', () async {
      final remoteAsset = await ctx.newRemoteAsset(ownerId: userId);
      final cloudIdAsset = await ctx.newRemoteAssetCloudId(id: remoteAsset.id);
      final localAsset = await ctx.newLocalAsset(
        checksumOption: const Option.none(),
        iCloudId: cloudIdAsset.cloudId,
        createdAt: cloudIdAsset.createdAt,
        adjustmentTime: cloudIdAsset.adjustmentTime,
        latitude: null,
        longitude: cloudIdAsset.longitude,
      );

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });

    test('handles no matching assets gracefully', () async {
      final localAsset = await ctx.newLocalAsset(checksumOption: const Option.none(), iCloudId: 'cloud-no-match');

      await sut.reconcileHashesFromCloudId();
      final updated = await sut.getById(localAsset.id);
      expect(updated?.checksum, isNull);
    });
  });

  group('getPreviousRemoteId', () {
    test('finds the owned remote asset that has the previous checksum', () async {
      final me = await ctx.newUser();
      final partner = await ctx.newUser();
      await ctx.newAuthUser(id: me.id);
      final original = await ctx.newRemoteAsset(ownerId: me.id, checksum: 'a');
      await ctx.newRemoteAsset(ownerId: partner.id, checksum: 'z');
      final edited = await ctx.newLocalAsset(checksum: 'b', previousChecksum: 'a');
      final partnerEdited = await ctx.newLocalAsset(checksum: 'c', previousChecksum: 'z');
      final untouched = await ctx.newLocalAsset(checksum: 'd');

      expect(await sut.getPreviousRemoteId(edited.id), original.id);
      expect(await sut.getPreviousRemoteId(partnerEdited.id), isNull);
      expect(await sut.getPreviousRemoteId(untouched.id), isNull);
    });
  });
}
