import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/backup_check_in.model.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/repositories/api.repository.dart';
import 'package:openapi/api.dart';

final backupCheckInApiRepositoryProvider = Provider(
  (ref) => BackupCheckInApiRepository(ref.watch(apiServiceProvider).assetsApi),
);

class BackupCheckInApiRepository extends ApiRepository {
  BackupCheckInApiRepository(this._api);

  final AssetsApi _api;

  Future<void> checkIn(BackupCheckIn checkIn) {
    return _api.checkInBackup(
      BackupCheckInDto(
        appVersion: checkIn.appVersion,
        lastUploadAt: checkIn.lastUploadAt?.toUtc(),
        waitingCount: checkIn.waitingCount,
        privateWaitingCount: Optional.present(checkIn.privateWaitingCount),
        refusedCount: Optional.present(checkIn.refusedCount),
        missingVideoCount: Optional.present(checkIn.missingVideoCount),
        backgroundRefreshAvailable: checkIn.backgroundRefreshAvailable,
        lowPowerMode: checkIn.lowPowerMode,
        photoAccess: switch (checkIn.photoAccess) {
          PhotoAccessLevel.full => BackupPhotoAccess.full,
          PhotoAccessLevel.limited => BackupPhotoAccess.limited,
          PhotoAccessLevel.denied => BackupPhotoAccess.denied,
        },
      ),
    );
  }
}
