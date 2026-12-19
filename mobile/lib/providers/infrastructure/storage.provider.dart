import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/infrastructure/repositories/device_asset_file.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';

final storageRepositoryProvider = Provider<StorageRepository>((ref) => StorageRepository());

final deviceAssetFileRepositoryProvider = Provider<DeviceAssetFileRepository>(
  (ref) => DeviceAssetFileRepository(ref.watch(nativeSyncApiProvider)),
);
