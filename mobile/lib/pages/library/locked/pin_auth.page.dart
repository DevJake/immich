import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart' show useState;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/locked_folder/password_unlock_form.widget.dart';
import 'package:immich_mobile/providers/local_auth.provider.dart';
import 'package:immich_mobile/providers/locked_folder.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/widgets/forms/pin_registration_form.dart';
import 'package:immich_mobile/widgets/forms/pin_verification_form.dart';
import 'package:logging/logging.dart';

@RoutePage()
class PinAuthPage extends HookConsumerWidget {
  final bool createPinCode;

  const PinAuthPage({super.key, this.createPinCode = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localAuthState = ref.watch(localAuthProvider);
    final showPinRegistrationForm = useState(createPinCode);
    final unlockMethodState = createPinCode
        ? const AsyncValue.data(LockedFolderUnlockMethod.pin)
        : ref.watch(lockedFolderUnlockMethodProvider);
    final unlockMethod = unlockMethodState.valueOrNull;

    void showBiometricEnabled(BuildContext hostContext) {
      hostContext.showSnackBar(
        SnackBar(
          content: Text(hostContext.t.biometric_auth_enabled, style: hostContext.textTheme.labelLarge),
          duration: const Duration(seconds: 3),
          backgroundColor: hostContext.colorScheme.primaryContainer,
        ),
      );
    }

    Future<bool> registerBiometric(String secret) async {
      final isRegistered = await ref.read(localAuthProvider.notifier).registerBiometric(context, secret);

      if (!isRegistered || !context.mounted) {
        return false;
      }

      showBiometricEnabled(context);
      unawaited(context.replaceRoute(const LockedFolderRoute()));
      return true;
    }

    Future<void> offerBiometricInLockedFolder(
      LocalAuthNotifier localAuth,
      BuildContext hostContext,
      String password,
    ) async {
      try {
        if (!await localAuth.claimBiometricOffer() || !hostContext.mounted) {
          return;
        }
        if (await localAuth.registerBiometric(hostContext, password) && hostContext.mounted) {
          showBiometricEnabled(hostContext);
        }
      } catch (error, stackTrace) {
        Logger('PinAuthPage').warning('Face ID offer after a password unlock failed', error, stackTrace);
      }
    }

    void openWithPassword(String password) {
      final localAuth = ref.read(localAuthProvider.notifier);
      final hostContext = Navigator.of(context, rootNavigator: true).context;
      unawaited(context.replaceRoute(const LockedFolderRoute()));
      if (localAuthState.canAuthenticate) {
        unawaited(offerBiometricInLockedFolder(localAuth, hostContext, password));
      }
    }

    Future<void> enableBiometricAuth() {
      return showDialog(
        context: context,
        builder: (buildContext) {
          return SimpleDialog(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (unlockMethod == LockedFolderUnlockMethod.password)
                      PasswordUnlockForm(
                        description: context.t.enable_biometric_auth_password_description,
                        onSuccess: (password) {
                          Navigator.pop(buildContext);
                          unawaited(registerBiometric(password));
                        },
                        autoFocus: true,
                        icon: Icons.fingerprint_rounded,
                        successIcon: Icons.fingerprint_rounded,
                      )
                    else
                      PinVerificationForm(
                        description: context.t.enable_biometric_auth_description,
                        onSuccess: (pinCode) {
                          Navigator.pop(buildContext);
                          unawaited(registerBiometric(pinCode));
                        },
                        autoFocus: true,
                        icon: Icons.fingerprint_rounded,
                        successIcon: Icons.fingerprint_rounded,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.t.locked_folder)),
      body: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 36.0),
            child: unlockMethodState.hasError
                ? Center(
                    child: Column(
                      children: [
                        Text(context.t.error_title, style: context.textTheme.labelLarge),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => ref.invalidate(lockedFolderUnlockMethodProvider),
                          child: Text(context.t.retry),
                        ),
                      ],
                    ),
                  )
                : unlockMethod == null
                ? const Center(child: CircularProgressIndicator())
                : unlockMethod == LockedFolderUnlockMethod.pin && showPinRegistrationForm.value
                ? Center(child: PinRegistrationForm(onDone: () => showPinRegistrationForm.value = false))
                : Column(
                    children: [
                      Center(
                        child: unlockMethod == LockedFolderUnlockMethod.password
                            ? PasswordUnlockForm(autoFocus: true, onSuccess: openWithPassword)
                            : PinVerificationForm(
                                autoFocus: true,
                                onSuccess: (_) {
                                  unawaited(context.replaceRoute(const LockedFolderRoute()));
                                },
                              ),
                      ),
                      const SizedBox(height: 24),
                      if (localAuthState.canAuthenticate) ...[
                        Padding(
                          padding: const EdgeInsets.only(right: 16.0),
                          child: TextButton.icon(
                            icon: const Icon(Icons.fingerprint, size: 28),
                            onPressed: () => unawaited(enableBiometricAuth()),
                            label: Text(
                              context.t.use_biometric,
                              style: context.textTheme.labelLarge?.copyWith(color: context.primaryColor, fontSize: 18),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
