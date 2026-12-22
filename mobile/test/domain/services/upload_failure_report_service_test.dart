import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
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

  test('private failures: a report that cannot be sent is kept for the next run', () async {
    when(() => repository.report(any(), any())).thenThrow(Exception('offline'));
    final failures = PrivateUploadFailures()..add('a', UploadVisibility.locked, UploadFailureReason.server);
    await expectLater(sut.report(failures), completes);

    when(() => repository.report(any(), any())).thenAnswer((_) async {});
    clearInteractions(repository);
    await sut.report(failures);

    verify(() => repository.report(any(), any())).called(1);
  });

  group('private failures: an item that fails on every run', () {
    late Drift db;
    late StoreService store;
    late DateTime now;

    setUp(() async {
      db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
      now = DateTime.utc(2026, 12, 20, 10);
    });

    tearDown(() async {
      await store.dispose();
      await db.close();
    });

    Future<void> runFailing(List<String> assetIds) {
      final failures = PrivateUploadFailures();
      for (final id in assetIds) {
        failures.add(id, UploadVisibility.locked, UploadFailureReason.server);
      }
      return UploadFailureReportService(
        repository,
        appVersion: () async => '4.0.0',
        store: store,
        now: () => now,
      ).report(failures);
    }

    List<int> reportedCounts() => verify(
      () => repository.report(captureAny(), any()),
    ).captured.map((counts) => (counts as PrivateUploadFailureCounts).total).toList();

    test('is reported once a day, even across app launches', () async {
      for (var run = 0; run < 48 * 4; run++) {
        await runFailing(['a']);
        now = now.add(const Duration(minutes: 15));
      }

      expect(reportedCounts(), [1, 1]);
    });

    test('does not hold back the report of another item', () async {
      await runFailing(['a']);
      now = now.add(const Duration(minutes: 5));
      await runFailing(['a', 'b', 'c']);

      expect(reportedCounts(), [1, 2]);
    });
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
