import 'package:immich_mobile/domain/models/album/local_album.model.dart';

class AlbumMirrorPolicy {
  const AlbumMirrorPolicy();

  bool shouldMirror(LocalAlbum album) =>
      throw UnimplementedError('AlbumMirrorPolicy.shouldMirror is built in IMF-007 slice 3');
}
