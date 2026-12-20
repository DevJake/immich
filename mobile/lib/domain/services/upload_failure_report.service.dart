import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/repositories/upload_failure_report_api.repository.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';

final uploadFailureReportServiceProvider = Provider(
  (ref) => UploadFailureReportService(ref.watch(uploadFailureReportApiRepositoryProvider)),
);

Future<String> _installedAppVersion() async => (await PackageInfo.fromPlatform()).version;

class UploadFailureReportService {
  UploadFailureReportService(this._repository, {Future<String> Function()? appVersion})
    : _appVersion = appVersion ?? _installedAppVersion;

  final UploadFailureReportApiRepository _repository;
  final Future<String> Function() _appVersion;
  final Logger _log = Logger('UploadFailureReportService');

  Future<void> report(PrivateUploadFailures failures) async {
    if (failures.isEmpty) {
      return;
    }
    final counts = failures.take();
    try {
      await _repository.report(counts, await _appVersion());
    } catch (error) {
      _log.warning('Could not report ${counts.total} private upload failures', error);
    }
  }
}
