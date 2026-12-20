import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';

class BackupCandidate {
  final LocalAsset asset;
  final UploadVisibility uploadVisibility;

  const BackupCandidate({required this.asset, this.uploadVisibility = UploadVisibility.timeline});

  static int compareUploadOrder(BackupCandidate a, BackupCandidate b) {
    final byVisibility = a.uploadVisibility.rank.compareTo(b.uploadVisibility.rank);
    if (byVisibility != 0) {
      return byVisibility;
    }
    final newestFirst = b.asset.createdAt.compareTo(a.asset.createdAt);
    if (newestFirst != 0) {
      return newestFirst;
    }
    return a.asset.id.compareTo(b.asset.id);
  }

  @override
  bool operator ==(Object other) =>
      other is BackupCandidate && other.asset == asset && other.uploadVisibility == uploadVisibility;

  @override
  int get hashCode => Object.hash(asset, uploadVisibility);

  @override
  String toString() => 'BackupCandidate(asset: ${asset.id}, uploadVisibility: ${uploadVisibility.name})';
}
