import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';

class BackupCandidate {
  final LocalAsset asset;
  final UploadVisibility uploadVisibility;
  final bool addsMotion;

  const BackupCandidate({
    required this.asset,
    this.uploadVisibility = UploadVisibility.timeline,
    this.addsMotion = false,
  });

  static int compareUploadOrder(BackupCandidate a, BackupCandidate b) {
    final byVisibility = a.uploadVisibility.rank.compareTo(b.uploadVisibility.rank);
    if (byVisibility != 0) {
      return byVisibility;
    }
    if (a.addsMotion != b.addsMotion) {
      return a.addsMotion ? 1 : -1;
    }
    final newestFirst = b.asset.createdAt.compareTo(a.asset.createdAt);
    if (newestFirst != 0) {
      return newestFirst;
    }
    return a.asset.id.compareTo(b.asset.id);
  }

  @override
  bool operator ==(Object other) =>
      other is BackupCandidate &&
      other.asset == asset &&
      other.uploadVisibility == uploadVisibility &&
      other.addsMotion == addsMotion;

  @override
  int get hashCode => Object.hash(asset, uploadVisibility, addsMotion);

  @override
  String toString() =>
      'BackupCandidate(asset: ${asset.id}, uploadVisibility: ${uploadVisibility.name}, addsMotion: $addsMotion)';
}
