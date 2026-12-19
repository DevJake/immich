import 'dart:io';

class DeviceAssetFiles {
  final File file;
  final File? motionFile;

  const DeviceAssetFiles({required this.file, this.motionFile});

  bool get isLivePhoto => motionFile != null;
}
