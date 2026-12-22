import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.drift.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/utils/option.dart';

import '../repository_context.dart';

void main() {
  late MediumRepositoryContext ctx;
  late BackupRepository sut;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await SettingsRepository.ensureInitialized(MediumRepositoryContext().db);
  });

  setUp(() {
    ctx = MediumRepositoryContext();
    sut = BackupRepository(ctx.db);
  });

  tearDown(() async {
    await ctx.dispose();
  });

  group('live photos the server holds without their video', () {
    late String userId;
    late String albumId;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      userId = (await ctx.newUser()).id;
      albumId = (await ctx.newLocalAlbum(backupSelection: BackupSelection.selected)).id;
    });

    tearDown(() => debugDefaultTargetPlatformOverride = null);

    Future<String> livePhoto({
      String? serverVideo,
      DateTime? binnedAt,
      bool isHidden = false,
      bool isSafetyNet = false,
      AssetPlaybackStyle playbackStyle = .livePhoto,
    }) async {
      final remote = await ctx.newRemoteAsset(ownerId: userId, livePhotoVideoId: serverVideo, deletedAt: binnedAt);
      final local = await ctx.newLocalAsset(
        checksum: remote.checksum,
        playbackStyle: playbackStyle,
        isHidden: isHidden,
        isSafetyNet: isSafetyNet,
      );
      if (!isHidden && !isSafetyNet) {
        await ctx.newLocalAlbumAsset(albumId: albumId, assetId: local.id);
      }
      return local.id;
    }

    test('are sent again, private ones as private uploads', () async {
      final timeline = await livePhoto();
      final hidden = await livePhoto(isHidden: true);
      final burst = await livePhoto(isSafetyNet: true);
      await livePhoto(serverVideo: 'video');
      await livePhoto(binnedAt: DateTime(2026));
      await livePhoto(playbackStyle: .image);

      final candidates = await sut.getMissingMotionCandidates(userId);

      expect(candidates.map((candidate) => (candidate.asset.id, candidate.uploadVisibility, candidate.addsMotion)), [
        (hidden, UploadVisibility.locked, true),
        (timeline, UploadVisibility.timeline, true),
        (burst, UploadVisibility.safetyNet, true),
      ]);
    });

    test('never count as waiting on her screens, and private ones are not in the visible total', () async {
      await livePhoto();
      await livePhoto(isHidden: true);

      expect(await sut.countVisibleMissingMotion(userId), 1);
      expect((await sut.getAllCounts(userId)).remainder, 0);
      expect(await sut.getCandidates(userId, onlyHashed: false), isEmpty);
    });

    test('are left alone on Android, where the server takes the video out of the photo', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await livePhoto();

      expect(await sut.getMissingMotionCandidates(userId), isEmpty);
    });
  });

  group('getAllCounts', () {
    late String userId;

    setUp(() async {
      final user = await ctx.newUser();
      userId = user.id;
    });

    test('returns zeros when no albums exist', () async {
      final result = await sut.getAllCounts(userId);
      expect(result.total, 0);
      expect(result.remainder, 0);
      expect(result.processing, 0);
    });

    test('returns zeros when no selected albums exist', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.none);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 0);
      expect(result.remainder, 0);
      expect(result.processing, 0);
    });

    test('counts asset in selected album as total and remainder', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 1);
      expect(result.remainder, 1);
      expect(result.processing, 0);
    });

    test('backed up asset reduces remainder', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final remote = await ctx.newRemoteAsset(ownerId: userId);
      final local = await ctx.newLocalAsset(checksum: remote.checksum);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: local.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 1);
      expect(result.remainder, 0);
      expect(result.processing, 0);
    });

    test('asset with null checksum is counted as processing', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset(checksumOption: const Option.none());
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 1);
      expect(result.remainder, 1);
      expect(result.processing, 1);
    });

    test('asset in excluded album is not counted even if also in selected album', () async {
      final selectedAlbum = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final excludedAlbum = await ctx.newLocalAlbum(backupSelection: BackupSelection.excluded);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: selectedAlbum.id, assetId: asset.id);
      await ctx.newLocalAlbumAsset(albumId: excludedAlbum.id, assetId: asset.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 0);
      expect(result.remainder, 0);
    });

    test('counts assets across multiple selected albums without duplicates', () async {
      final album1 = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final album2 = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album1.id, assetId: asset.id);
      await ctx.newLocalAlbumAsset(albumId: album2.id, assetId: asset.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 1);
    });

    test('backed up asset for different user is still counted as remainder', () async {
      final otherUser = await ctx.newUser();
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final remote = await ctx.newRemoteAsset(ownerId: otherUser.id);
      final local = await ctx.newLocalAsset(checksum: remote.checksum);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: local.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 1);
      expect(result.remainder, 1);
    });

    test('mixed assets produce correct combined counts', () async {
      final selectedAlbum = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);

      final remote1 = await ctx.newRemoteAsset(ownerId: userId);
      final local1 = await ctx.newLocalAsset(checksum: remote1.checksum);
      await ctx.newLocalAlbumAsset(albumId: selectedAlbum.id, assetId: local1.id);

      final local2 = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: selectedAlbum.id, assetId: local2.id);

      final local3 = await ctx.newLocalAsset(checksumOption: const Option.none());
      await ctx.newLocalAlbumAsset(albumId: selectedAlbum.id, assetId: local3.id);

      final result = await sut.getAllCounts(userId);
      expect(result.total, 3);
      expect(result.remainder, 2);
      expect(result.processing, 1);
    });
  });

  group('getCandidates', () {
    late String userId;

    setUp(() async {
      final user = await ctx.newUser();
      userId = user.id;
    });

    test('returns empty list when no selected albums exist', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.none);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getCandidates(userId);
      expect(result, isEmpty);
    });

    test('returns asset in selected album that is not backed up', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getCandidates(userId);
      expect(result.length, 1);
      expect(result.first.asset.id, asset.id);
    });

    test('excludes asset already backed up for the same user', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final remote = await ctx.newRemoteAsset(ownerId: userId);
      final local = await ctx.newLocalAsset(checksum: remote.checksum);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: local.id);

      final result = await sut.getCandidates(userId);
      expect(result, isEmpty);
    });

    test('includes asset backed up for a different user', () async {
      final otherUser = await ctx.newUser();
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final remote = await ctx.newRemoteAsset(ownerId: otherUser.id);
      final local = await ctx.newLocalAsset(checksum: remote.checksum);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: local.id);

      final result = await sut.getCandidates(userId);
      expect(result.length, 1);
      expect(result.first.asset.id, local.id);
    });

    test('excludes asset in excluded album even if also in selected album', () async {
      final selectedAlbum = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final excludedAlbum = await ctx.newLocalAlbum(backupSelection: BackupSelection.excluded);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: selectedAlbum.id, assetId: asset.id);
      await ctx.newLocalAlbumAsset(albumId: excludedAlbum.id, assetId: asset.id);

      final result = await sut.getCandidates(userId);
      expect(result, isEmpty);
    });

    test('excludes asset with null checksum when onlyHashed is true', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset(checksumOption: const Option.none());
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getCandidates(userId);
      expect(result, isEmpty);
    });

    test('includes asset with null checksum when onlyHashed is false', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset(checksumOption: const Option.none());
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      final result = await sut.getCandidates(userId, onlyHashed: false);
      expect(result.length, 1);
      expect(result.first.asset.id, asset.id);
    });

    test('returns assets ordered by createdAt descending', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset1 = await ctx.newLocalAsset(createdAt: DateTime(2024, 1, 1));
      final asset2 = await ctx.newLocalAsset(createdAt: DateTime(2024, 3, 1));
      final asset3 = await ctx.newLocalAsset(createdAt: DateTime(2024, 2, 1));
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset1.id);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset2.id);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset3.id);

      final result = await sut.getCandidates(userId);
      expect(result.map((a) => a.asset.id).toList(), [asset2.id, asset3.id, asset1.id]);
    });

    test('does not return duplicate when asset is in multiple selected albums', () async {
      final album1 = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final album2 = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album1.id, assetId: asset.id);
      await ctx.newLocalAlbumAsset(albumId: album2.id, assetId: asset.id);

      final result = await sut.getCandidates(userId);
      expect(result.length, 1);
      expect(result.first.asset.id, asset.id);
    });

    test('marks an asset only when the saved server list does not accept its upload extension', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final asset = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);

      expect(await sut.markIfUnsupported(asset.id, '.djvu'), isFalse);

      await SettingsRepository.instance.write(SettingsKey.supportedFileExtensions, {'.jpg', '.mp4'});
      addTearDown(() => SettingsRepository.instance.clear([SettingsKey.supportedFileExtensions]));

      expect(await sut.markIfUnsupported(asset.id, '.JPG'), isFalse);
      expect(await sut.getCandidates(userId), hasLength(1));

      expect(await sut.markIfUnsupported(asset.id, ''), isTrue);
      expect(await sut.markIfUnsupported(asset.id, '.mpv'), isTrue);
      expect(await sut.getCandidates(userId), isEmpty);
    });

    test('counts neither private items nor items outside the backup as refused', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final hidden = await ctx.newLocalAsset(unsupported: true, isHidden: true);
      final burstFrame = await ctx.newLocalAsset(unsupported: true, isSafetyNet: true);
      for (final asset in [hidden, burstFrame]) {
        await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);
      }
      await ctx.newLocalAsset(unsupported: true);

      expect(await sut.countRefusedByServer(userId), 0);
    });

    test('counts private items that wait, hashed or not, apart from the visible ones', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final photo = await ctx.newLocalAsset();
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: photo.id);
      await ctx.newLocalAsset(isHidden: true);
      await ctx.newLocalAsset(isSafetyNet: true);
      final unhashed = await ctx.newLocalAsset(isHidden: true);
      await (ctx.db.update(
        ctx.db.localAssetEntity,
      )..where((row) => row.id.equals(unhashed.id))).write(const LocalAssetEntityCompanion(checksum: Value(null)));
      final locked = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.locked);
      await ctx.newLocalAsset(checksum: locked.checksum, isHidden: true);

      expect(await sut.countPrivateWaiting(userId), 3);
      expect(await sut.countWaiting(userId), 4);
      expect((await sut.getAllCounts(userId)).remainder, 1);
    });

    test('leaves marked assets out until the marks are cleared, unless they are on the server', () async {
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final photo = await ctx.newLocalAsset();
      final scan = await ctx.newLocalAsset(unsupported: true);
      final remote = await ctx.newRemoteAsset(ownerId: userId);
      final uploaded = await ctx.newLocalAsset(checksum: remote.checksum, unsupported: true);
      for (final asset in [photo, scan, uploaded]) {
        await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);
      }

      expect(await sut.getAllCounts(userId), (total: 2, remainder: 1, processing: 0));
      expect(await sut.countRefusedByServer(userId), 1);
      expect((await sut.getCandidates(userId)).map((candidate) => candidate.asset.id), [photo.id]);

      await sut.clearUnsupported();

      expect(await sut.getAllCounts(userId), (total: 3, remainder: 2, processing: 0));
      expect(
        (await sut.getCandidates(userId)).map((candidate) => candidate.asset.id),
        unorderedEquals([photo.id, scan.id]),
      );
    });
  });

  late String userId;

  setUp(() async {
    final user = await ctx.newUser();
    userId = user.id;
  });

  Future<LocalAssetEntityData> markPrivacy(
    LocalAssetEntityData asset, {
    bool hidden = false,
    bool safetyNet = false,
  }) async {
    await (ctx.db.update(ctx.db.localAssetEntity)..where((row) => row.id.equals(asset.id))).write(
      LocalAssetEntityCompanion(isHidden: Value(hidden), isSafetyNet: Value(safetyNet)),
    );
    return asset;
  }

  test('backup: hidden assets are candidates with locked visibility', () async {
    final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
    final photo = await ctx.newLocalAsset();
    await ctx.newLocalAlbumAsset(albumId: album.id, assetId: photo.id);
    final hidden = await markPrivacy(await ctx.newLocalAsset(), hidden: true);
    final hiddenSafetyNet = await markPrivacy(await ctx.newLocalAsset(), hidden: true, safetyNet: true);

    final candidates = await sut.getCandidates(userId);

    expect(
      {for (final candidate in candidates) candidate.asset.id: candidate.uploadVisibility},
      {
        photo.id: UploadVisibility.timeline,
        hidden.id: UploadVisibility.locked,
        hiddenSafetyNet.id: UploadVisibility.locked,
      },
    );
    expect(await sut.getAllCounts(userId), (total: 1, remainder: 1, processing: 0));
  });

  test('backup: safety-net assets are candidates with safety-net visibility', () async {
    final unselected = await ctx.newLocalAlbum(backupSelection: BackupSelection.none);
    final burstFrame = await markPrivacy(await ctx.newLocalAsset(), safetyNet: true);
    final sharedAlbumAsset = await markPrivacy(await ctx.newLocalAsset(), safetyNet: true);
    await ctx.newLocalAlbumAsset(albumId: unselected.id, assetId: sharedAlbumAsset.id);

    final candidates = await sut.getCandidates(userId);

    expect(
      {for (final candidate in candidates) candidate.asset.id: candidate.uploadVisibility},
      {burstFrame.id: UploadVisibility.safetyNet, sharedAlbumAsset.id: UploadVisibility.safetyNet},
    );
    expect(await sut.getAllCounts(userId), (total: 0, remainder: 0, processing: 0));
  });

  test('backup: candidates are ordered locked first, then timeline newest first, then safety net', () async {
    final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
    final newestSafetyNet = await markPrivacy(
      await ctx.newLocalAsset(createdAt: DateTime(2025, 6, 1)),
      safetyNet: true,
    );
    final olderTimeline = await ctx.newLocalAsset(createdAt: DateTime(2023, 1, 1));
    final newerTimeline = await ctx.newLocalAsset(createdAt: DateTime(2024, 1, 1));
    final oldestLocked = await markPrivacy(await ctx.newLocalAsset(createdAt: DateTime(2020, 1, 1)), hidden: true);
    for (final asset in [newestSafetyNet, olderTimeline, newerTimeline, oldestLocked]) {
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);
    }

    final candidates = await sut.getCandidates(userId);

    expect(candidates.map((candidate) => candidate.asset.id), [
      oldestLocked.id,
      newerTimeline.id,
      olderTimeline.id,
      newestSafetyNet.id,
    ]);
  });

  test('hidden and safety-net assets outside selected albums are still hashed', () async {
    final unselected = await ctx.newLocalAlbum(backupSelection: BackupSelection.none);
    final selected = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
    final hidden = await markPrivacy(await ctx.newLocalAsset(checksumOption: const Option.none()), hidden: true);
    final burstFrame = await markPrivacy(await ctx.newLocalAsset(checksumOption: const Option.none()), safetyNet: true);
    await ctx.newLocalAlbumAsset(albumId: unselected.id, assetId: burstFrame.id);
    final coveredByAlbum = await markPrivacy(
      await ctx.newLocalAsset(checksumOption: const Option.none()),
      hidden: true,
    );
    await ctx.newLocalAlbumAsset(albumId: selected.id, assetId: coveredByAlbum.id);
    await markPrivacy(await ctx.newLocalAsset(), hidden: true);
    await ctx.newLocalAsset(checksumOption: const Option.none());

    final toHash = await LocalAlbumRepository(ctx.db).getPrivateAssetsToHash();

    expect(toHash.map((asset) => asset.id), unorderedEquals([hidden.id, burstFrame.id]));
  });

  test('a hidden asset already uploaded to the locked folder is not uploaded again', () async {
    final remote = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.locked);
    await markPrivacy(await ctx.newLocalAsset(checksum: remote.checksum), hidden: true);

    expect(await sut.getCandidates(userId), isEmpty);
    expect(await sut.getAllCounts(userId), (total: 0, remainder: 0, processing: 0));
  });
}
