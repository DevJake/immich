import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';

class BackupCandidate {
  final LocalAsset asset;
  final UploadVisibility uploadVisibility;

  const BackupCandidate({required this.asset, this.uploadVisibility = UploadVisibility.timeline});

  static int compareUploadOrder(BackupCandidate a, BackupCandidate b) {
    final byVisibility = _uploadRank(a.uploadVisibility).compareTo(_uploadRank(b.uploadVisibility));
    if (byVisibility != 0) {
      return byVisibility;
    }
    final newestFirst = b.asset.createdAt.compareTo(a.asset.createdAt);
    if (newestFirst != 0) {
      return newestFirst;
    }
    return a.asset.id.compareTo(b.asset.id);
  }

  static int _uploadRank(UploadVisibility visibility) => switch (visibility) {
    UploadVisibility.locked => 0,
    UploadVisibility.timeline => 1,
    UploadVisibility.safetyNet => 2,
  };

  @override
  bool operator ==(Object other) =>
      other is BackupCandidate && other.asset == asset && other.uploadVisibility == uploadVisibility;

  @override
  int get hashCode => Object.hash(asset, uploadVisibility);

  @override
  String toString() => 'BackupCandidate(asset: ${asset.id}, uploadVisibility: ${uploadVisibility.name})';
}
