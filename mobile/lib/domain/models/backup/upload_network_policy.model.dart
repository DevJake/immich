import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';

abstract final class UploadNetworkPolicy {
  static bool requiresWiFi(BaseAsset asset) => asset.isVideo;
}
