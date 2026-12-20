import 'package:immich_mobile/domain/models/asset/asset_metadata.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';

enum UploadVisibility {
  locked(AssetVisibility.locked, rank: 0, priority: 0),
  timeline(AssetVisibility.timeline, rank: 1, priority: 5),
  safetyNet(AssetVisibility.hidden, rank: 2, priority: 9);

  const UploadVisibility(this.serverVisibility, {required this.rank, required this.priority});

  final AssetVisibility serverVisibility;
  final int rank;
  final int priority;

  bool get needsNativeFiles => this != timeline;

  bool get isVisible => this == timeline;

  Map<String, String> get uploadFields => this == timeline ? const {} : {'visibility': serverVisibility.name};

  List<RemoteAssetMetadataItem> get uploadMetadata => this == locked ? const [deviceImportMetadata] : const [];

  AssetVisibility get motionPartVisibility => this == locked ? AssetVisibility.locked : AssetVisibility.hidden;
}
