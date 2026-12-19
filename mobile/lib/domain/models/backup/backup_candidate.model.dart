import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';

class BackupCandidate {
  final LocalAsset asset;
  final UploadVisibility uploadVisibility;

  const BackupCandidate({required this.asset, this.uploadVisibility = UploadVisibility.timeline});

  static int compareUploadOrder(BackupCandidate a, BackupCandidate b) =>
      throw UnimplementedError('BackupCandidate.compareUploadOrder is built in IMF-007 slice 2');

  @override
  bool operator ==(Object other) =>
      other is BackupCandidate && other.asset == asset && other.uploadVisibility == uploadVisibility;

  @override
  int get hashCode => Object.hash(asset, uploadVisibility);

  @override
  String toString() => 'BackupCandidate(asset: ${asset.id}, uploadVisibility: ${uploadVisibility.name})';
}
