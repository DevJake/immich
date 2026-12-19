import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/models/auth/login_response.model.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/repositories/api.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:openapi/api.dart';

final authApiRepositoryProvider = Provider((ref) => AuthApiRepository(ref.watch(apiServiceProvider)));

class SessionAuthStatus {
  final bool hasPassword;
  final bool hasPinCode;
  final bool isElevated;

  const SessionAuthStatus({required this.hasPassword, required this.hasPinCode, required this.isElevated});
}

class AuthApiRepository extends ApiRepository {
  final ApiService _apiService;

  AuthApiRepository(this._apiService);

  Future<void> changePassword({required String currentPassword, required String newPassword}) async {
    await _apiService.authenticationApi.changePassword(
      ChangePasswordDto(password: currentPassword, newPassword: newPassword),
    );
  }

  Future<LoginResponse> login(String email, String password) async {
    final loginResponseDto = await checkNull(
      _apiService.authenticationApi.login(LoginCredentialDto(email: email, password: password)),
    );

    return LoginResponse.fromDto(loginResponseDto);
  }

  Future<void> logout() async {
    if (_apiService.apiClient.basePath.isEmpty) {
      return;
    }

    await _apiService.authenticationApi.logout().timeout(const Duration(seconds: 7));
  }

  Future<bool> unlockPinCode(String pinCode) async {
    try {
      await _apiService.authenticationApi.unlockAuthSession(SessionUnlockDto(pinCode: Optional.present(pinCode)));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<SessionAuthStatus?> getAuthStatus() async {
    final dto = await _apiService.authenticationApi.getAuthStatus();
    if (dto == null) {
      return null;
    }

    return SessionAuthStatus(hasPassword: dto.password, hasPinCode: dto.pinCode, isElevated: dto.isElevated);
  }

  Future<void> unlockSession(LockedFolderSecret secret) {
    return _apiService.authenticationApi.unlockAuthSession(switch (secret) {
      LockedFolderPassword(:final password) => SessionUnlockDto(password: Optional.present(password)),
      LockedFolderPin(:final pin) => SessionUnlockDto(pinCode: Optional.present(pin)),
    });
  }

  Future<void> setupPinCode(String pinCode) {
    return _apiService.authenticationApi.setupPinCode(PinCodeSetupDto(pinCode: pinCode));
  }

  Future<void> lockPinCode() {
    return _apiService.authenticationApi.lockAuthSession();
  }
}
