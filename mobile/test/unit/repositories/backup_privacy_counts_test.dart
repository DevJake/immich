import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.drift.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/user.model.dart';
import 'package:immich_mobile/domain/services/user.service.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:mocktail/mocktail.dart';

import '../../medium/repository_context.dart';

class _MockUserService extends Mock implements UserService {}

void main() {
  late MediumRepositoryContext ctx;
  late BackupRepository sut;
  late String userId;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await SettingsRepository.ensureInitialized(MediumRepositoryContext().db);
  });

  setUp(() async {
    ctx = MediumRepositoryContext();
    sut = BackupRepository(ctx.db);
    userId = (await ctx.newUser()).id;
  });

  tearDown(() async {
    await ctx.dispose();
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

  test('getAllCounts ignores hidden and safety-net assets', () async {
    final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
    final normal = await ctx.newLocalAsset();
    await ctx.newLocalAlbumAsset(albumId: album.id, assetId: normal.id);
    final hiddenInAlbum = await markPrivacy(await ctx.newLocalAsset(), hidden: true);
    await ctx.newLocalAlbumAsset(albumId: album.id, assetId: hiddenInAlbum.id);
    final safetyNetInAlbum = await markPrivacy(await ctx.newLocalAsset(), safetyNet: true);
    await ctx.newLocalAlbumAsset(albumId: album.id, assetId: safetyNetInAlbum.id);
    await markPrivacy(await ctx.newLocalAsset(), hidden: true);
    await markPrivacy(await ctx.newLocalAsset(), safetyNet: true);
    final uploadedHidden = await ctx.newRemoteAsset(ownerId: userId);
    await markPrivacy(await ctx.newLocalAsset(checksum: uploadedHidden.checksum), hidden: true);

    final result = await sut.getAllCounts(userId);

    expect(result.total, 1);
    expect(result.remainder, 1);
    expect(result.processing, 0);
  });

  test('isPrivateUpload is true only for hidden, safety-net, and unknown assets', () async {
    final normal = await ctx.newLocalAsset();
    final hidden = await markPrivacy(await ctx.newLocalAsset(), hidden: true);
    final safetyNet = await markPrivacy(await ctx.newLocalAsset(), safetyNet: true);

    expect(await sut.isPrivateUpload(normal.id), isFalse);
    expect(await sut.isPrivateUpload(hidden.id), isTrue);
    expect(await sut.isPrivateUpload(safetyNet.id), isTrue);
    expect(await sut.isPrivateUpload('no-such-asset'), isTrue);
  });

  test('the remaining-uploads list leaves out hidden and safety-net candidates', () async {
    final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
    final normal = await ctx.newLocalAsset();
    await ctx.newLocalAlbumAsset(albumId: album.id, assetId: normal.id);
    final hiddenInAlbum = await markPrivacy(await ctx.newLocalAsset(), hidden: true);
    await ctx.newLocalAlbumAsset(albumId: album.id, assetId: hiddenInAlbum.id);
    await markPrivacy(await ctx.newLocalAsset(), safetyNet: true);
    final userService = _MockUserService();
    when(
      () => userService.tryGetMyUser(),
    ).thenReturn(UserDto(id: userId, email: 'a@b.c', name: 'a', profileChangedAt: DateTime(2026)));
    when(() => userService.watchMyUser()).thenAnswer((_) => const Stream.empty());
    final container = ProviderContainer(
      overrides: [
        driftProvider.overrideWithValue(ctx.db),
        currentUserProvider.overrideWith((ref) => CurrentUserProvider(userService)),
      ],
    );
    addTearDown(container.dispose);

    final candidates = await container.read(backupCandidateProvider.future);

    expect(candidates.map((asset) => asset.id), [normal.id]);
  });
}
