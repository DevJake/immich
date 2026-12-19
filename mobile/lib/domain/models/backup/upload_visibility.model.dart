import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';

enum UploadVisibility {
  locked(AssetVisibility.locked),
  timeline(AssetVisibility.timeline),
  safetyNet(AssetVisibility.hidden);

  const UploadVisibility(this.serverVisibility);

  final AssetVisibility serverVisibility;
}
