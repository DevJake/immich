import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_network_policy.model.dart';

import '../../../fixtures/asset.stub.dart';

void main() {
  test('photos may upload on mobile data', () {
    expect(UploadNetworkPolicy.requiresWiFi(LocalAssetStub.image1), isFalse);
  });

  test('live photos, motion part included, may upload on mobile data', () {
    final livePhoto = LocalAssetStub.image1.copyWith(playbackStyle: AssetPlaybackStyle.livePhoto);

    expect(UploadNetworkPolicy.requiresWiFi(livePhoto), isFalse);
  });

  test('videos wait for Wi-Fi', () {
    final video = LocalAssetStub.image1.copyWith(type: AssetType.video, playbackStyle: AssetPlaybackStyle.video);

    expect(UploadNetworkPolicy.requiresWiFi(video), isTrue);
  });
}
