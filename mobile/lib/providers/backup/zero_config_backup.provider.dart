import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';

final zeroConfigBackupProvider = Provider.autoDispose<ZeroConfigBackup>(
  (ref) => ZeroConfigBackup(ref.watch(settingsProvider), ref.watch(backupProvider.notifier)),
);

class ZeroConfigBackup {
  final SettingsRepository _settings;
  final BackupNotifier _backupNotifier;

  const ZeroConfigBackup(this._settings, this._backupNotifier);

  Future<void> startAfterLogin(String userId) async {
    await _settings.write(SettingsKey.backupEnabled, true);
    await _backupNotifier.startForegroundBackup(userId);
  }
}
