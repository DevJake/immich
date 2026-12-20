import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/repositories/api.repository.dart';
import 'package:openapi/api.dart';

final uploadFailureReportApiRepositoryProvider = Provider(
  (ref) => UploadFailureReportApiRepository(ref.watch(apiServiceProvider).assetsApi),
);

class UploadFailureReportApiRepository extends ApiRepository {
  UploadFailureReportApiRepository(this._api);

  final AssetsApi _api;

  Future<void> report(PrivateUploadFailureCounts counts, String appVersion) {
    return _api.reportUploadFailures(
      UploadFailureReportDto(
        locked: counts.locked,
        safetyNet: counts.safetyNet,
        reasons: counts.reasons,
        appVersion: appVersion,
      ),
    );
  }
}
