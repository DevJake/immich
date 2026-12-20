import 'package:immich_mobile/domain/models/auth/session_auth_status.model.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/infrastructure/repositories/session_auth_api.repository.dart';

class LockedFolderUnlockService implements LockedFolderUnlock {
  final SessionAuthApiRepository _sessionAuthApiRepository;

  const LockedFolderUnlockService(this._sessionAuthApiRepository);

  @override
  Future<LockedFolderUnlockMethod> unlockMethod() async => methodFor(await _sessionAuthApiRepository.getAuthStatus());

  static LockedFolderUnlockMethod methodFor(SessionAuthStatus status) =>
      status.hasPassword ? LockedFolderUnlockMethod.password : LockedFolderUnlockMethod.pin;

  @override
  Future<bool> unlock(LockedFolderSecret secret) => _sessionAuthApiRepository.unlockSession(secret);
}
