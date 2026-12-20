import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/background_worker.service.dart';
import 'package:immich_mobile/presentation/widgets/backup/back_up_now_button.widget.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';
import 'package:mocktail/mocktail.dart';

import '../../../unit/presentation/presentation_context.dart';

class _MockBackgroundWorkerFgService extends Mock implements BackgroundWorkerFgService {}

class _MockForegroundUploadService extends Mock implements ForegroundUploadService {}

class _MockBackgroundUploadService extends Mock implements BackgroundUploadService {}

void main() {
  late _MockBackgroundWorkerFgService workerService;
  late _MockBackgroundUploadService backgroundUploadService;
  late PresentationContext context;

  setUp(() async {
    workerService = _MockBackgroundWorkerFgService();
    backgroundUploadService = _MockBackgroundUploadService();
    when(() => workerService.backUpNow()).thenAnswer((_) async {});
    context = await PresentationContext.create();
    addTearDown(context.dispose);
  });

  List<Override> overrides() => [
    backgroundWorkerFgServiceProvider.overrideWithValue(workerService),
    backupProvider.overrideWith(
      (ref) => BackupNotifier(
        _MockForegroundUploadService(),
        backgroundUploadService,
        UploadSpeedManager(),
        isPrivateUpload: (_) => SynchronousFuture(false),
      ),
    ),
  ];

  testWidgets('back up now: hidden where iOS cannot keep a backup running after the app is left', (tester) async {
    when(() => workerService.canBackUpNow()).thenAnswer((_) async => false);

    await tester.pumpTestWidget(context, const BackUpNowButton(), overrides: overrides());

    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('back up now: hidden when the platform check fails', (tester) async {
    when(() => workerService.canBackUpNow()).thenAnswer((_) => Future.error(Exception('no channel')));

    await tester.pumpTestWidget(context, const BackUpNowButton(), overrides: overrides());

    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('back up now: hands the backup from the app to an iOS continued task', (tester) async {
    when(() => workerService.canBackUpNow()).thenAnswer((_) async => true);

    await tester.pumpTestWidget(context, const BackUpNowButton(), overrides: overrides());
    await tester.tap(find.text('Back up now'));
    await tester.pump();

    verifyInOrder([() => workerService.backUpNow(), () => backgroundUploadService.stopHandOff()]);
  });

  testWidgets('back up now: the in-app backup keeps running when iOS refuses the continued task', (tester) async {
    when(() => workerService.canBackUpNow()).thenAnswer((_) async => true);
    when(() => workerService.backUpNow()).thenAnswer((_) => Future.error(Exception('refused')));

    await tester.pumpTestWidget(context, const BackUpNowButton(), overrides: overrides());
    await tester.tap(find.text('Back up now'));
    await tester.pump();

    verify(() => workerService.backUpNow()).called(1);
    verifyNever(() => backgroundUploadService.stopHandOff());
  });
}
