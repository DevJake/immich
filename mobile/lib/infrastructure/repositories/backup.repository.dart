import 'dart:async';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/local/album_asset.drift.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.drift.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/backup_candidate.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.drift.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';

@DriftAccessor()
class BackupRepository extends DatabaseAccessor<Drift> with $BackupRepositoryMixin {
  BackupRepository(super.attachedDatabase);

  Drift get _db => attachedDatabase;

  JoinedSelectStatement<$LocalAlbumAssetEntityTable, LocalAlbumAssetEntityData> _getExcludedSubquery() {
    return _db.localAlbumAssetEntity.selectOnly()
      ..addColumns([_db.localAlbumAssetEntity.assetId])
      ..join([
        innerJoin(
          _db.localAlbumEntity,
          _db.localAlbumAssetEntity.albumId.equalsExp(_db.localAlbumEntity.id),
          useColumns: false,
        ),
      ])
      ..where(_db.localAlbumEntity.backupSelection.equalsValue(BackupSelection.excluded));
  }

  Future<({int total, int remainder, int processing})> getAllCounts(String userId) async {
    const sql = '''
        SELECT
        COUNT(*) AS total_count,
        COUNT(*) FILTER (WHERE lae.checksum IS NULL) AS processing_count,
        COUNT(*) FILTER (WHERE rae.id IS NULL) AS remainder_count
        FROM local_asset_entity lae
        LEFT JOIN main.remote_asset_entity rae
            ON lae.checksum = rae.checksum AND rae.owner_id = ?1
        WHERE lae.is_hidden = 0
        AND lae.is_safety_net = 0
        AND EXISTS (
            SELECT 1
            FROM local_album_asset_entity laa
            INNER JOIN main.local_album_entity la on laa.album_id = la.id
            WHERE laa.asset_id = lae.id
                AND la.backup_selection = ?2
        )
        AND NOT EXISTS (
            SELECT 1
            FROM local_album_asset_entity laa
            INNER JOIN main.local_album_entity la on laa.album_id = la.id
            WHERE laa.asset_id = lae.id
                AND la.backup_selection = ?3
        )
        AND (lae.unsupported = 0 OR rae.id IS NOT NULL);
      ''';

    final row = await _db
        .customSelect(
          sql,
          variables: [
            Variable.withString(userId),
            Variable.withInt(BackupSelection.selected.index),
            Variable.withInt(BackupSelection.excluded.index),
          ],
          readsFrom: {_db.localAlbumAssetEntity, _db.localAlbumEntity, _db.localAssetEntity, _db.remoteAssetEntity},
        )
        .getSingle();

    final data = row.data;
    return (
      total: (data['total_count'] as int?) ?? 0,
      remainder: (data['remainder_count'] as int?) ?? 0,
      processing: (data['processing_count'] as int?) ?? 0,
    );
  }

  Future<int> countRefusedByServer(String userId) {
    final uploaded = _db.remoteAssetEntity.selectOnly()
      ..addColumns([_db.remoteAssetEntity.checksum])
      ..where(_db.remoteAssetEntity.ownerId.equals(userId) & _db.remoteAssetEntity.checksum.isNotNull());
    return _db.localAssetEntity
        .count(
          where: (lae) =>
              lae.unsupported.equals(true) &
              lae.isHidden.equals(false) &
              lae.isSafetyNet.equals(false) &
              _inSelectedAlbum(lae) &
              (lae.checksum.isNull() | lae.checksum.isNotInQuery(uploaded)),
        )
        .getSingle();
  }

  Future<bool> isPrivateUpload(String localAssetId) async {
    final row = await (_db.localAssetEntity.select()..where((lae) => lae.id.equals(localAssetId))).getSingleOrNull();
    return row == null || row.isHidden || row.isSafetyNet;
  }

  Expression<bool> _inSelectedAlbum($LocalAssetEntityTable lae) {
    final selectedAlbumIds = _db.localAlbumEntity.selectOnly(distinct: true)
      ..addColumns([_db.localAlbumEntity.id])
      ..where(_db.localAlbumEntity.backupSelection.equalsValue(BackupSelection.selected));

    return existsQuery(
          _db.localAlbumAssetEntity.selectOnly()
            ..addColumns([_db.localAlbumAssetEntity.assetId])
            ..where(
              _db.localAlbumAssetEntity.albumId.isInQuery(selectedAlbumIds) &
                  _db.localAlbumAssetEntity.assetId.equalsExp(lae.id),
            ),
        ) &
        lae.id.isNotInQuery(_getExcludedSubquery());
  }

  Expression<bool> _isWaiting($LocalAssetEntityTable lae, String userId) {
    final uploaded = _db.remoteAssetEntity.selectOnly()
      ..addColumns([_db.remoteAssetEntity.checksum])
      ..where(_db.remoteAssetEntity.checksum.equalsExp(lae.checksum) & _db.remoteAssetEntity.ownerId.equals(userId));
    return (_isPrivate(lae) | _inSelectedAlbum(lae)) & notExistsQuery(uploaded) & lae.unsupported.equals(false);
  }

  Expression<bool> _isPrivate($LocalAssetEntityTable lae) => lae.isHidden.equals(true) | lae.isSafetyNet.equals(true);

  Future<int> countWaiting(String userId) =>
      _db.localAssetEntity.count(where: (lae) => _isWaiting(lae, userId)).getSingle();

  Future<int> countPrivateWaiting(String userId) async {
    final toUpload = await _db.localAssetEntity
        .count(where: (lae) => _isPrivate(lae) & _isWaiting(lae, userId))
        .getSingle();
    final toLock = await getRemoteIdsToLock(userId);
    return toUpload + toLock.length;
  }

  Future<List<BackupCandidate>> getCandidates(String userId, {bool onlyHashed = true}) async {
    final query = _db.localAssetEntity.select()..where((lae) => _isWaiting(lae, userId));

    if (onlyHashed) {
      query.where((lae) => lae.checksum.isNotNull());
    }

    final candidates = await query.map(_toCandidate).get();
    return candidates..sort(BackupCandidate.compareUploadOrder);
  }

  Expression<bool> _lacksMotionOnServer($LocalAssetEntityTable lae, String userId) {
    final stillAlone = _db.remoteAssetEntity.selectOnly()
      ..addColumns([_db.remoteAssetEntity.id])
      ..where(
        _db.remoteAssetEntity.checksum.equalsExp(lae.checksum) &
            _db.remoteAssetEntity.ownerId.equals(userId) &
            _db.remoteAssetEntity.livePhotoVideoId.isNull() &
            _db.remoteAssetEntity.deletedAt.isNull(),
      );
    return lae.playbackStyle.equalsValue(AssetPlaybackStyle.livePhoto) & existsQuery(stillAlone);
  }

  Future<List<BackupCandidate>> getMissingMotionCandidates(String userId) async {
    if (!CurrentPlatform.isIOS) {
      return const [];
    }
    final query = _db.localAssetEntity.select()
      ..where((lae) => _lacksMotionOnServer(lae, userId) & (_isPrivate(lae) | _inSelectedAlbum(lae)));
    final candidates = await query.map((row) => _toCandidate(row, addsMotion: true)).get();
    return candidates..sort(BackupCandidate.compareUploadOrder);
  }

  Future<int> countVisibleMissingMotion(String userId) async {
    final candidates = await getMissingMotionCandidates(userId);
    return candidates.where((candidate) => candidate.uploadVisibility.isVisible).length;
  }

  static BackupCandidate _toCandidate(LocalAssetEntityData row, {bool addsMotion = false}) =>
      BackupCandidate(asset: row.toDto(), uploadVisibility: _uploadVisibilityOf(row), addsMotion: addsMotion);

  static UploadVisibility _uploadVisibilityOf(LocalAssetEntityData row) {
    if (row.isHidden) {
      return UploadVisibility.locked;
    }
    if (row.isSafetyNet) {
      return UploadVisibility.safetyNet;
    }
    return UploadVisibility.timeline;
  }

  Future<Map<String, String>> getChecksumsBelievedUploaded(String userId) async {
    final onDevice = _db.localAssetEntity.selectOnly()
      ..addColumns([_db.localAssetEntity.checksum])
      ..where(_db.localAssetEntity.checksum.equalsExp(_db.remoteAssetEntity.checksum));
    final query = _db.remoteAssetEntity.selectOnly()
      ..addColumns([_db.remoteAssetEntity.id, _db.remoteAssetEntity.checksum])
      ..where(_db.remoteAssetEntity.ownerId.equals(userId) & existsQuery(onDevice));

    return {
      for (final row in await query.get())
        row.read(_db.remoteAssetEntity.id)!: row.read(_db.remoteAssetEntity.checksum)!,
    };
  }

  Future<void> forgetRemoteAssets(Set<String> remoteIds) => _db.batch((batch) {
    for (final id in remoteIds) {
      batch.deleteWhere(_db.assetFaceEntity, (row) => row.assetId.equals(id));
      batch.deleteWhere(_db.remoteAssetEntity, (row) => row.id.equals(id));
    }
  });

  Future<List<String>> getRemoteIdsToLock(String userId) {
    final query = _db.remoteAssetEntity.selectOnly(distinct: true)
      ..addColumns([_db.remoteAssetEntity.id])
      ..join([
        innerJoin(
          _db.localAssetEntity,
          _db.localAssetEntity.checksum.equalsExp(_db.remoteAssetEntity.checksum),
          useColumns: false,
        ),
      ])
      ..where(
        _db.remoteAssetEntity.ownerId.equals(userId) &
            _db.remoteAssetEntity.visibility.equalsValue(AssetVisibility.locked).not() &
            _db.localAssetEntity.isHidden.equals(true),
      );

    return query.map((row) => row.read(_db.remoteAssetEntity.id)!).get();
  }

  Future<List<String>> getSafetyNetRemoteIdsInRegisteredAlbums(String userId) {
    final livePhotoParts = _db.remoteAssetEntity.createAlias('live_photo_still');
    final query = _db.remoteAssetEntity.selectOnly(distinct: true)
      ..addColumns([_db.remoteAssetEntity.id])
      ..join([
        innerJoin(
          _db.localAssetEntity,
          _db.localAssetEntity.checksum.equalsExp(_db.remoteAssetEntity.checksum),
          useColumns: false,
        ),
      ])
      ..where(
        _db.remoteAssetEntity.ownerId.equals(userId) &
            _db.remoteAssetEntity.visibility.equalsValue(AssetVisibility.hidden) &
            _db.localAssetEntity.isHidden.equals(false) &
            _db.localAssetEntity.isSafetyNet.equals(false) &
            _inSelectedAlbum(_db.localAssetEntity) &
            notExistsQuery(
              livePhotoParts.select()..where((still) => still.livePhotoVideoId.equalsExp(_db.remoteAssetEntity.id)),
            ),
      );

    return query.map((row) => row.read(_db.remoteAssetEntity.id)!).get();
  }

  Future<void> setRemoteVisibility(Iterable<String> remoteIds, AssetVisibility visibility) async {
    for (final slice in remoteIds.slices(kDriftMaxChunk)) {
      await (_db.remoteAssetEntity.update()..where((rae) => rae.id.isIn(slice))).write(
        RemoteAssetEntityCompanion(visibility: Value(visibility)),
      );
    }
  }

  Future<bool> markIfUnsupported(String assetId, String extension) async {
    final supported = SettingsRepository.instance.appConfig.supportedFileExtensions;
    if (supported == null || supported.contains(extension.toLowerCase())) {
      return false;
    }

    await _db.managers.localAssetEntity
        .filter((e) => e.id.equals(assetId))
        .update((o) => o(unsupported: const Value(true)));
    return true;
  }

  Future<void> clearUnsupported() {
    return _db.managers.localAssetEntity
        .filter((e) => e.unsupported.equals(true))
        .update((o) => o(unsupported: const Value(false)));
  }
}
