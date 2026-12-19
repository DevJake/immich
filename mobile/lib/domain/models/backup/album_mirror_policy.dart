import 'package:immich_mobile/domain/models/album/local_album.model.dart';

class AlbumMirrorPolicy {
  const AlbumMirrorPolicy();

  bool shouldMirror(LocalAlbum album) => album.kind == LocalAlbumKind.user;
}
