import 'dart:io';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.drift.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/visibility_reconcile.service.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart' show ApiException;

import '../../medium/repository_context.dart';
import '../../repository.mocks.dart';

void main() {
  late MediumRepositoryContext ctx;
  late BackupRepository backupRepository;
  late MockAssetApiRepository assetApi;
  late VisibilityReconcileService sut;
  late String userId;
  late String albumId;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await SettingsRepository.ensureInitialized(MediumRepositoryContext().db);
    registerFallbackValue(const Option<AssetVisibility>.none());
  });

  setUp(() async {
    ctx = MediumRepositoryContext();
    backupRepository = BackupRepository(ctx.db);
    assetApi = MockAssetApiRepository();
    when(() => assetApi.update(any(), visibility: any(named: 'visibility'))).thenAnswer((_) async {});
    when(() => assetApi.markDeviceImports(any())).thenAnswer((_) async {});
    sut = VisibilityReconcileService(backupRepository, assetApi);
    userId = (await ctx.newUser()).id;
    albumId = (await ctx.newLocalAlbum(backupSelection: BackupSelection.selected)).id;
  });

  tearDown(() async {
    await ctx.dispose();
  });

  Future<LocalAssetEntityData> deviceAsset(String checksum, {bool hidden = false, bool safetyNet = false}) async {
    final asset = await ctx.newLocalAsset(checksum: checksum);
    await ctx.newLocalAlbumAsset(albumId: albumId, assetId: asset.id);
    await (ctx.db.update(ctx.db.localAssetEntity)..where((row) => row.id.equals(asset.id))).write(
      LocalAssetEntityCompanion(isHidden: Value(hidden), isSafetyNet: Value(safetyNet)),
    );
    return asset;
  }

  Future<AssetVisibility> serverVisibility(String remoteId) async {
    final row = await (ctx.db.select(ctx.db.remoteAssetEntity)..where((r) => r.id.equals(remoteId))).getSingle();
    return row.visibility;
  }

  List<(List<String>, AssetVisibility)> capturedUpdates() =>
      verify(() => assetApi.update(captureAny(), visibility: captureAny(named: 'visibility'))).captured
          .slices(2)
          .map((call) => (call[0] as List<String>, (call[1] as Option<AssetVisibility>).unwrapOrNull!))
          .toList();

  test('reconcile: a device-hidden asset already on the server is moved to locked', () async {
    final onTimeline = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.timeline);
    final inSafetyNet = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.hidden);
    final unrelated = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.timeline);
    await deviceAsset(onTimeline.checksum, hidden: true);
    await deviceAsset(inSafetyNet.checksum, hidden: true, safetyNet: true);
    await deviceAsset(unrelated.checksum);

    await sut.reconcile(userId);

    final updates = capturedUpdates();
    expect(updates, hasLength(1));
    expect(updates.single.$1, unorderedEquals([onTimeline.id, inSafetyNet.id]));
    expect(updates.single.$2, AssetVisibility.locked);
    expect(await serverVisibility(onTimeline.id), AssetVisibility.locked);
    expect(await serverVisibility(unrelated.id), AssetVisibility.timeline);
  });

  test('reconcile: a device-hidden asset moved to locked is marked as a device import first', () async {
    final onTimeline = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.timeline);
    final inSafetyNet = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.hidden);
    final shownOnDevice = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.hidden);
    await deviceAsset(onTimeline.checksum, hidden: true);
    await deviceAsset(inSafetyNet.checksum, hidden: true, safetyNet: true);
    await deviceAsset(shownOnDevice.checksum);

    await sut.reconcile(userId);

    final calls = verifyInOrder([
      () => assetApi.markDeviceImports(captureAny()),
      () => assetApi.update(any(), visibility: const Option.some(AssetVisibility.locked)),
    ]);
    final marked = calls.first.captured;
    expect(marked, hasLength(1));
    expect(marked.single, unorderedEquals([onTimeline.id, inSafetyNet.id]));
  });

  test(
    'reconcile: a safety-net asset that appears in a registered album is moved to timeline without re-upload',
    () async {
      final safetyNet = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.hidden);
      final stillSafetyNet = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.hidden);
      final motionPart = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.hidden);
      await ctx.newRemoteAsset(ownerId: userId, livePhotoVideoId: motionPart.id);
      await deviceAsset(safetyNet.checksum);
      await deviceAsset(stillSafetyNet.checksum, safetyNet: true);
      await deviceAsset(motionPart.checksum);

      await sut.reconcile(userId);

      final updates = capturedUpdates();
      expect(updates, hasLength(1));
      expect(updates.single.$1, [safetyNet.id]);
      expect(updates.single.$2, AssetVisibility.timeline);
      expect(await serverVisibility(safetyNet.id), AssetVisibility.timeline);
      expect(await backupRepository.getCandidates(userId), isEmpty);
    },
  );

  group('reconcile: when the server refuses', () {
    late List<String> hiddenIds;

    setUp(() async {
      hiddenIds = [];
      for (var i = 0; i < 9; i++) {
        final remote = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.timeline);
        await deviceAsset(remote.checksum, hidden: true);
        hiddenIds.add(remote.id);
      }
    });

    void refuse(bool Function(List<String> ids) isRefused, ApiException exception) {
      when(() => assetApi.update(any(), visibility: any(named: 'visibility'))).thenAnswer((invocation) async {
        if (isRefused(invocation.positionalArguments.first as List<String>)) {
          throw exception;
        }
      });
    }

    test('one photo, the others are still locked and only that one counts as waiting', () async {
      final refused = hiddenIds[4];
      refuse((ids) => ids.contains(refused), ApiException(HttpStatus.badRequest, 'No access'));

      await sut.reconcileSafely(userId);

      for (final id in hiddenIds) {
        expect(await serverVisibility(id), id == refused ? AssetVisibility.timeline : AssetVisibility.locked);
      }
      expect(await backupRepository.countPrivateWaiting(userId), 1);
    });

    test('because it cannot be reached, nothing is repeated photo by photo', () async {
      refuse(
        (_) => true,
        ApiException.withInner(HttpStatus.badRequest, 'Socket', const SocketException('down'), StackTrace.empty),
      );

      await sut.reconcileSafely(userId);

      verify(() => assetApi.update(any(), visibility: any(named: 'visibility'))).called(1);
      expect(await backupRepository.countPrivateWaiting(userId), 9);
    });
  });

  test('reconcile: a locked server asset un-hidden on the device stays locked', () async {
    final locked = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.locked);
    await deviceAsset(locked.checksum);
    final lockedSafetyNet = await ctx.newRemoteAsset(ownerId: userId, visibility: AssetVisibility.locked);
    await deviceAsset(lockedSafetyNet.checksum, safetyNet: true);

    await sut.reconcile(userId);

    verifyNever(() => assetApi.update(any(), visibility: any(named: 'visibility')));
    expect(await serverVisibility(locked.id), AssetVisibility.locked);
    expect(await backupRepository.getCandidates(userId), isEmpty);
  });
}
