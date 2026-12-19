import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/domain/models/auth/session_auth_status.model.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/domain/services/locked_folder_unlock.service.dart';
import 'package:immich_mobile/infrastructure/repositories/session_auth_api.repository.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/local_auth.service.dart';
import 'package:immich_mobile/services/secure_storage.service.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:logging/logging.dart';

class LockedGuard extends AutoRouteGuard {
  final SessionAuthApiRepository _authApiRepository;
  final LockedFolderUnlock _unlock;
  final SecureStorageService _secureStorageService;
  final LocalAuthService _localAuth;
  final _log = Logger("AuthGuard");

  LockedGuard(
    ApiService apiService,
    SecureStorageService secureStorageService,
    LocalAuthService localAuth, {
    SessionAuthApiRepository? authApiRepository,
  }) : this._(
         authApiRepository ?? SessionAuthApiRepository(apiService.authenticationApi),
         secureStorageService,
         localAuth,
       );

  LockedGuard._(this._authApiRepository, this._secureStorageService, this._localAuth)
    : _unlock = LockedFolderUnlockService(_authApiRepository);

  @override
  Future<void> onNavigation(NavigationResolver resolver, StackRouter router) async {
    final authStatus = await _fetchAuthStatus();

    if (authStatus == null) {
      unawaited(router.push(PinAuthRoute()));
      return;
    }

    final method = LockedFolderUnlockService.methodFor(authStatus);

    /// Check if a pincode has been created but this user. Show the form to create if not exist
    if (method == LockedFolderUnlockMethod.pin && !authStatus.hasPinCode) {
      unawaited(router.push(PinAuthRoute(createPinCode: true)));
    }

    if (authStatus.isElevated) {
      resolver.next(true);
      return;
    }

    /// Check if the user has the pincode saved in secure storage, meaning
    /// the user has enabled the biometric authentication
    final storedSecret = await _readStoredSecret(method);
    if (storedSecret == null) {
      unawaited(router.push(PinAuthRoute()));
      return;
    }

    try {
      final bool isAuth = await _localAuth.authenticate();

      if (!isAuth) {
        resolver.next(false);
        return;
      }

      final isUnlocked = await _unlock.unlock(switch (method) {
        LockedFolderUnlockMethod.password => LockedFolderPassword(storedSecret),
        LockedFolderUnlockMethod.pin => LockedFolderPin(storedSecret),
      });

      if (isUnlocked) {
        resolver.next(true);
        return;
      }

      // PIN code has changed, need to re-enter to access
      await _secureStorageService.delete(kSecuredLockedFolderSecret);
      unawaited(router.push(PinAuthRoute()));
    } on PlatformException catch (error) {
      switch (error.code) {
        case auth_error.notAvailable:
          _log.severe("notAvailable: $error");
        case auth_error.notEnrolled:
          _log.severe("not enrolled");
        default:
          _log.severe("error");
      }

      resolver.next(false);
    } catch (error) {
      _log.severe("Failed to access locked page", error);
      resolver.next(false);
    }
  }

  Future<SessionAuthStatus?> _fetchAuthStatus() async {
    try {
      return await _authApiRepository.getAuthStatus();
    } catch (error) {
      _log.warning("Could not fetch the session auth status", error);
      return null;
    }
  }

  Future<String?> _readStoredSecret(LockedFolderUnlockMethod method) async {
    final secret = await _secureStorageService.read(kSecuredLockedFolderSecret);
    if (secret != null) {
      return secret;
    }

    final legacyPinCode = await _secureStorageService.read(kLegacySecuredPinCode);
    if (legacyPinCode == null) {
      return null;
    }

    await _secureStorageService.delete(kLegacySecuredPinCode);
    if (method != LockedFolderUnlockMethod.pin) {
      return null;
    }

    await _secureStorageService.write(kSecuredLockedFolderSecret, legacyPinCode);
    return legacyPinCode;
  }
}
