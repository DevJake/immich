import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/repositories/upload_failure_report_api.repository.dart';
import 'package:mocktail/mocktail.dart';

class MockUploadFailureReportApiRepository extends Mock implements UploadFailureReportApiRepository {}

void main() {
  late MockUploadFailureReportApiRepository repository;
  late UploadFailureReportService sut;

  setUpAll(() {
    registerFallbackValue(const PrivateUploadFailureCounts(locked: 0, safetyNet: 0, reasons: {}));
  });

  setUp(() {
    repository = MockUploadFailureReportApiRepository();
    when(() => repository.report(any(), any())).thenAnswer((_) async {});
    sut = UploadFailureReportService(repository, appVersion: () async => '4.0.0');
  });

  test('private failures: one report per run counts locked and safety-net items by reason', () async {
    final failures = PrivateUploadFailures()
      ..add('a', UploadVisibility.locked, UploadFailureReason.assetNotFound)
      ..add('b', UploadVisibility.locked, UploadFailureReason.assetNotFound)
      ..add('c', UploadVisibility.safetyNet, UploadFailureReason.network);

    await sut.report(failures);
    await sut.report(failures);

    final captured = verify(() => repository.report(captureAny(), '4.0.0')).captured;
    expect(captured, hasLength(1));
    final counts = captured.single as PrivateUploadFailureCounts;
    expect(counts.locked, 2);
    expect(counts.safetyNet, 1);
    expect(counts.reasons, {'asset not found': 2, 'network': 1});
  });

  test('private failures: timeline failures and later successes are not reported', () async {
    final failures = PrivateUploadFailures()
      ..add('timeline', UploadVisibility.timeline, UploadFailureReason.server)
      ..add('retried', UploadVisibility.locked, UploadFailureReason.network)
      ..succeed('retried');

    await sut.report(failures);

    verifyNever(() => repository.report(any(), any()));
  });

  test('private failures: a report that cannot be sent is dropped quietly', () async {
    when(() => repository.report(any(), any())).thenThrow(Exception('offline'));
    final failures = PrivateUploadFailures()..add('a', UploadVisibility.locked, UploadFailureReason.server);

    await expectLater(sut.report(failures), completes);
    expect(failures.isEmpty, isTrue);
  });

  test('private failures: an app version lookup failure is swallowed too', () async {
    sut = UploadFailureReportService(repository, appVersion: () => Future.error(Exception('no package info')));
    final failures = PrivateUploadFailures()..add('a', UploadVisibility.safetyNet, UploadFailureReason.server);

    await expectLater(sut.report(failures), completes);
    verifyNever(() => repository.report(any(), any()));
  });

  test('private failures: upload error messages map to short classes without file names', () {
    const notFound = {'Asset not found on device'};
    UploadFailureReason classify(String message) =>
        UploadFailureReason.fromUploadError(message, assetNotFoundMessages: notFound);

    expect(classify('Asset not found on device'), UploadFailureReason.assetNotFound);
    expect(classify('Quota has been exceeded!'), UploadFailureReason.quota);
    expect(classify('Error(413) File is too large to upload'), UploadFailureReason.tooLarge);
    expect(classify('ClientException: Connection closed before full header was received'), UploadFailureReason.network);
    expect(classify('SocketException: Connection refused'), UploadFailureReason.network);
    expect(classify('Upload failed with status 500 for IMG_0001.HEIC'), UploadFailureReason.failed);
    expect(
      UploadFailureReason.values.map((reason) => reason.label),
      everyElement(matches(RegExp(r'^[a-z][a-z -]{0,31}$'))),
    );
  });
}
