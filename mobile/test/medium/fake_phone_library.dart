import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:mocktail/mocktail.dart';

typedef FakePhoneAlbum = ({String id, PlatformAlbumKind kind, Set<String> assetIds});

class FakePhoneLibrary extends Mock implements NativeSyncApi {
  final Map<String, PlatformAsset> assets = {};
  final Map<String, FakePhoneAlbum> albums = {};
  final Set<String> unreadableAlbums = {};
  final List<({Set<String> updated, Set<String> deleted})> _history = [];
  int? _checkpoint;
  int? _scanStart;
  void Function(String albumId)? onReadAlbum;
  void Function()? onChangesRead;

  bool get hasCheckpoint => _checkpoint != null;

  void addAlbum(String id, {PlatformAlbumKind kind = PlatformAlbumKind.user, Set<String> assetIds = const {}}) {
    albums[id] = (id: id, kind: kind, assetIds: {...assetIds});
    _history.add((updated: {}, deleted: {}));
  }

  void editPhoto(String id, {required int editedAt}) {
    assets[id] = PlatformAsset.decode(assets[id]!.encode())..updatedAt = editedAt;
    _history.add((updated: {id}, deleted: {}));
  }

  void removeAlbum(String id) {
    albums.remove(id);
    _history.add((updated: {}, deleted: {}));
  }

  void takePhoto(String id, {String recents = 'recents', int takenAt = 1000}) {
    assets[id] = PlatformAsset(
      id: id,
      name: '$id.jpg',
      type: 1,
      createdAt: takenAt,
      updatedAt: takenAt,
      durationMs: 0,
      orientation: 0,
      isFavorite: false,
      playbackStyle: PlatformAssetPlaybackStyle.image,
    );
    albums[recents]!.assetIds.add(id);
    _history.add((updated: {id}, deleted: {}));
  }

  void putInAlbum(String albumId, String assetId) {
    albums[albumId]!.assetIds.add(assetId);
    _history.add((updated: {}, deleted: {}));
  }

  void revealHidden(String albumId, Set<String> ids) {
    for (final id in ids) {
      assets[id] = PlatformAsset(
        id: id,
        name: '$id.jpg',
        type: 1,
        createdAt: 500,
        updatedAt: 500,
        durationMs: 0,
        orientation: 0,
        isFavorite: false,
        playbackStyle: PlatformAssetPlaybackStyle.image,
        isHidden: true,
      );
    }
    addAlbum(albumId, kind: PlatformAlbumKind.hidden, assetIds: ids);
  }

  @override
  Future<bool> shouldFullSync() async => _checkpoint == null;

  @override
  Future<void> checkpointSync() async {
    _checkpoint = _scanStart ?? _history.length;
    _scanStart = null;
  }

  @override
  Future<void> clearSyncCheckpoint() async {
    _checkpoint = null;
    _scanStart = _history.length;
  }

  @override
  Future<void> cancelSync() async {}

  @override
  Future<SyncDelta> getMediaChanges() async {
    final changes = _history.skip(_checkpoint!).toList();
    _scanStart = _history.length;
    final updated = {for (final change in changes) ...change.updated}.where(assets.containsKey).toList();
    final delta = SyncDelta(
      hasChanges: changes.isNotEmpty,
      updates: [for (final id in updated) assets[id]!],
      deletes: [for (final change in changes) ...change.deleted],
      assetAlbums: {
        for (final id in updated)
          id: [
            for (final album in albums.values)
              if (album.assetIds.contains(id)) album.id,
          ],
      },
    );
    onChangesRead?.call();
    return delta;
  }

  @override
  Future<List<PlatformAlbum>> getAlbums() async {
    final listed = [
      for (final album in albums.values)
        PlatformAlbum(
          id: album.id,
          name: album.id,
          updatedAt: 2000,
          isCloud: album.kind == PlatformAlbumKind.cloudShared,
          assetCount: album.assetIds.length,
          kind: album.kind,
        ),
    ];
    return listed..sort((a, b) => a.id.compareTo(b.id));
  }

  @override
  Future<int> getAssetsCountSince(String albumId, int timestamp) async => 0;

  @override
  Future<List<PlatformAsset>> getAssetsForAlbum(String albumId, {int? updatedTimeCond}) async {
    onReadAlbum?.call(albumId);
    if (unreadableAlbums.contains(albumId)) {
      throw Exception('The photo library did not answer');
    }
    return [for (final id in albums[albumId]!.assetIds) assets[id]!];
  }

  @override
  Future<List<CloudIdResult>> getCloudIdForAssetIds(List<String> assetIds) async => [];
}
