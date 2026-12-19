import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/repositories/auth_api.repository.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/auth.service.dart';
import 'package:immich_mobile/services/local_auth.service.dart';
import 'package:immich_mobile/services/secure_storage.service.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:logging/logging.dart';

class LockedGuard extends AutoRouteGuard {
  final AuthApiRepository _authApiRepository;
  final LockedFolderUnlock _unlock;
  final SecureStorageService _secureStorageService;
  final LocalAuthService _localAuth;
  final _log = Logger("AuthGuard");

  LockedGuard(
    ApiService apiService,
    this._secureStorageService,
    this._localAuth, {
    AuthApiRepository? authApiRepository,
    LockedFolderUnlock? unlock,
  }) : _authApiRepository = authApiRepository ?? AuthApiRepository(apiService),
       _unlock = unlock ?? ApiLockedFolderUnlock(authApiRepository ?? AuthApiRepository(apiService));

  @override
  Future<void> onNavigation(NavigationResolver resolver, StackRouter router) async {
    final authStatus = await _authApiRepository.getAuthStatus();

    if (authStatus == null) {
      resolver.next(false);
      return;
    }

    final method = ApiLockedFolderUnlock.methodFor(authStatus);

    if (method == LockedFolderUnlockMethod.pin && !authStatus.hasPinCode) {
      unawaited(router.push(PinAuthRoute(createPinCode: true)));
    }

    if (authStatus.isElevated) {
      resolver.next(true);
      return;
    }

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

      _log.warning("Stored locked folder secret was refused; biometric unlock is disabled until it is re-enabled");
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
