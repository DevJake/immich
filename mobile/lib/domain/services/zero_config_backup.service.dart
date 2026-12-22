import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';

class ZeroConfigBackupService {
  final SettingsRepository _settings;
  final Future<void> Function(String userId) _startBackup;

  const ZeroConfigBackupService(this._settings, this._startBackup);

  Future<void> enable() => _settings.write(SettingsKey.backupEnabled, true);

  Future<void> startAfterLogin(String userId) async {
    await enable();
    await _startBackup(userId);
  }

  Future<void> resumeOnAppStart(
    String userId, {
    required bool canUploadNow,
    required void Function() deferUntilResumed,
  }) async {
    await enable();
    if (!canUploadNow) {
      deferUntilResumed();
      return;
    }
    await _startBackup(userId);
  }
}
