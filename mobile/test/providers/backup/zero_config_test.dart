import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/services/local_album.service.dart';
import 'package:immich_mobile/infrastructure/repositories/local_album.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/pages/backup/backup.page.dart';
import 'package:immich_mobile/presentation/widgets/backup/backup_toggle_button.widget.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/backup/backup_album.provider.dart';
import 'package:immich_mobile/providers/backup/zero_config_backup.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';
import 'package:immich_mobile/widgets/settings/backup_settings/backup_settings.dart';
import 'package:mocktail/mocktail.dart';

import '../../infrastructure/repository.mock.dart';
import '../../medium/repository_context.dart';
import '../../service.mocks.dart';
import '../../unit/presentation/presentation_context.dart';

class _MockForegroundUploadService extends Mock implements ForegroundUploadService {}

class _MockBackgroundUploadService extends Mock implements BackgroundUploadService {}

void main() {
  late _MockForegroundUploadService foregroundUploadService;
  late _MockBackgroundUploadService backgroundUploadService;

  setUpAll(() {
    registerFallbackValue(Completer<void>());
    registerFallbackValue(const UploadCallbacks());
    registerFallbackValue(<SortLocalAlbumsBy>{});
  });

  setUp(() {
    foregroundUploadService = _MockForegroundUploadService();
    backgroundUploadService = _MockBackgroundUploadService();
    when(
      () => foregroundUploadService.getBackupCounts(any()),
    ).thenAnswer((_) async => (total: 0, remainder: 0, processing: 0));
    when(
      () => foregroundUploadService.uploadCandidates(any(), any(), callbacks: any(named: 'callbacks')),
    ).thenAnswer((_) async {});
    when(() => backgroundUploadService.cancel()).thenAnswer((_) async => 0);
  });

  Override backupNotifierOverride() => backupProvider.overrideWith(
    (ref) => BackupNotifier(foregroundUploadService, backgroundUploadService, UploadSpeedManager()),
  );

  test('zero-config: backup starts after login with no album picker or settings', () async {
    final ctx = MediumRepositoryContext();
    addTearDown(ctx.dispose);
    final settings = await SettingsRepository.ensureInitialized(ctx.db);
    addTearDown(SettingsRepository.reset);
    await settings.write(SettingsKey.backupEnabled, false);
    await settings.write(SettingsKey.backupSyncAlbums, false);

    final container = ProviderContainer(overrides: [backupNotifierOverride()]);
    addTearDown(container.dispose);

    await container.read(zeroConfigBackupProvider).startAfterLogin('user-1');

    expect(settings.appConfig.backup.enabled, isTrue);
    expect(settings.appConfig.backup.syncAlbums, isTrue);
    verify(
      () => foregroundUploadService.uploadCandidates('user-1', any(), callbacks: any(named: 'callbacks')),
    ).called(1);
  });

  testWidgets('zero-config: the backup page shows no album selection and no sync-albums toggle', (tester) async {
    final context = await PresentationContext.create();
    addTearDown(context.dispose);
    final binaryMessenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    binaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    final backgroundSync = MockBackgroundSyncManager();
    when(backgroundSync.syncRemote).thenAnswer((_) async => true);
    final localAlbums = MockLocalAlbumRepository();
    when(() => localAlbums.getAll(sortBy: any(named: 'sortBy'))).thenAnswer((_) async => []);

    final overrides = [
      backupNotifierOverride(),
      backgroundSyncProvider.overrideWithValue(backgroundSync),
      backupAlbumProvider.overrideWith((ref) => BackupAlbumNotifier(LocalAlbumService(localAlbums))),
    ];

    await tester.pumpTestWidget(context, const BackupPage(), overrides: overrides, expectSettle: false);
    await tester.pump();

    expect(find.text('Backup Albums'), findsNothing);
    expect(find.text('Albums to be backed up'), findsNothing);
    expect(find.text('Select'), findsNothing);
    expect(find.byType(BackupToggleButton), findsOneWidget);

    await tester.pumpTestWidget(context, const BackupSettings(), overrides: overrides, expectSettle: false);
    await tester.pump();

    expect(find.text('Sync albums'), findsNothing);
    expect(find.text('Organize into albums'), findsOneWidget);
  });
}
