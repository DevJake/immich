import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/repositories/upload_failure_report_api.repository.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';

final uploadFailureReportServiceProvider = Provider(
  (ref) => UploadFailureReportService(ref.watch(uploadFailureReportApiRepositoryProvider), store: Store),
);

Future<String> _installedAppVersion() async => (await PackageInfo.fromPlatform()).version;

class UploadFailureReportService {
  UploadFailureReportService(
    this._repository, {
    Future<String> Function()? appVersion,
    this._store,
    DateTime Function()? now,
  }) : _appVersion = appVersion ?? _installedAppVersion,
       _now = now ?? DateTime.now;

  static const repeatAfter = Duration(days: 1);

  final UploadFailureReportApiRepository _repository;
  final Future<String> Function() _appVersion;
  final StoreService? _store;
  final DateTime Function() _now;
  final Logger _log = Logger('UploadFailureReportService');

  Future<void> report(PrivateUploadFailures failures) async {
    final now = _now();
    final reported = _reportedSince(now.subtract(repeatAfter));
    failures.discard(reported.keys.toSet());
    if (failures.isEmpty) {
      return;
    }
    final assetIds = failures.assetIds;
    final counts = failures.countsOf(assetIds);
    try {
      await _repository.report(counts, await _appVersion());
      failures.discard(assetIds);
      await _store?.put(
        StoreKey.reportedPrivateFailures,
        jsonEncode({...reported, for (final assetId in assetIds) assetId: now.millisecondsSinceEpoch}),
      );
    } catch (error) {
      _log.warning('Could not report ${counts.total} private upload failures', error);
    }
  }

  Map<String, int> _reportedSince(DateTime oldest) {
    try {
      final stored = _store?.tryGet(StoreKey.reportedPrivateFailures);
      if (stored == null) {
        return {};
      }
      final reported = (jsonDecode(stored) as Map<String, dynamic>).cast<String, int>();
      return {
        for (final MapEntry(key: assetId, value: at) in reported.entries)
          if (at > oldest.millisecondsSinceEpoch) assetId: at,
      };
    } catch (error) {
      _log.warning('Could not read which private failures were reported', error);
      return {};
    }
  }
}
