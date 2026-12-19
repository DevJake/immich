import 'dart:io';

import 'package:immich_mobile/data/server/api_repository.dart';
import 'package:immich_mobile/domain/models/auth/session_auth_status.model.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:openapi/api.dart';

class SessionAuthApiRepository extends ApiRepository {
  final AuthenticationApi _api;

  const SessionAuthApiRepository(this._api);

  Future<SessionAuthStatus> getAuthStatus() async {
    final dto = await _api.getAuthStatus();
    if (dto == null) {
      throw const LockedFolderStatusUnavailable();
    }

    return SessionAuthStatus(hasPassword: dto.password, hasPinCode: dto.pinCode, isElevated: dto.isElevated);
  }

  Future<bool> unlockSession(LockedFolderSecret secret) async {
    try {
      await _api.unlockAuthSession(switch (secret) {
        LockedFolderPassword(:final password) => SessionUnlockDto(password: Optional.present(password)),
        LockedFolderPin(:final pin) => SessionUnlockDto(pinCode: Optional.present(pin)),
      });
      return true;
    } on ApiException catch (error) {
      if (_isRefusedSecret(error)) {
        return false;
      }
      rethrow;
    }
  }

  static bool _isRefusedSecret(ApiException error) =>
      error.innerException == null && (error.code == HttpStatus.badRequest || error.code == HttpStatus.unauthorized);
}
