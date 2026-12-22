import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/backup_check_in.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/repositories/backup_check_in_api.repository.dart';
import 'package:package_info_plus/package_info_plus.dart';

final backupCheckInServiceProvider = Provider((ref) {
  final backupRepository = ref.watch(driftProvider).backupRepository;
  return BackupCheckInService(
    ref.watch(backupCheckInApiRepositoryProvider),
    Store,
    visibleWaiting: (userId) async => (await backupRepository.getAllCounts(userId)).remainder,
    privateWaiting: backupRepository.countPrivateWaiting,
    visibleRefused: backupRepository.countRefusedByServer,
    visibleMissingVideo: backupRepository.countVisibleMissingMotion,
    deviceState: ref.watch(backgroundWorkerFgServiceProvider).backupDeviceState,
    photoPermission: ref.watch(galleryPermissionServiceProvider).galleryStatus,
    appVersion: () async => (await PackageInfo.fromPlatform()).version,
  );
});
