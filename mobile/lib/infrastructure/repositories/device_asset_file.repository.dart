import 'dart:io';

import 'package:immich_mobile/domain/models/asset/device_asset_files.model.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:logging/logging.dart';

class DeviceAssetFileRepository {
  final NativeSyncApi _nativeSyncApi;
  final Logger _log = Logger('DeviceAssetFileRepository');

  DeviceAssetFileRepository(this._nativeSyncApi);

  Future<int?> getUploadSize(String assetId) async {
    try {
      return await _nativeSyncApi.getAssetUploadSize(assetId);
    } catch (error) {
      _log.warning("Could not read the upload size of asset $assetId", error);
      return null;
    }
  }

  Future<DeviceAssetFiles?> getFiles(String assetId) async {
    try {
      final files = await _nativeSyncApi.getAssetFiles(assetId, allowNetworkAccess: true);
      if (files == null) {
        _log.warning("The photo library has no asset $assetId");
        return null;
      }

      final motionFilePath = files.motionFilePath;
      return DeviceAssetFiles(
        file: File(files.filePath),
        motionFile: motionFilePath == null ? null : File(motionFilePath),
      );
    } catch (error, stackTrace) {
      _log.warning("Could not export the files of asset $assetId", error, stackTrace);
      return null;
    }
  }
}
