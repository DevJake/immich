import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/zero_config_backup.service.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';

final zeroConfigBackupProvider = Provider.autoDispose<ZeroConfigBackupService>(
  (ref) =>
      ZeroConfigBackupService(ref.watch(settingsProvider), ref.watch(backupProvider.notifier).continueForegroundBackup),
);
