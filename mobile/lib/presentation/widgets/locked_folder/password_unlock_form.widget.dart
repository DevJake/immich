import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/providers/locked_folder.provider.dart';

class PasswordUnlockForm extends HookConsumerWidget {
  final void Function(String password) onSuccess;
  final bool autoFocus;
  final String? description;
  final IconData? icon;
  final IconData? successIcon;

  const PasswordUnlockForm({
    super.key,
    required this.onSuccess,
    this.autoFocus = false,
    this.description,
    this.icon,
    this.successIcon,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final passwordController = useTextEditingController();
    final errorText = useState<String?>(null);
    final isVerified = useState(false);
    final isBusy = useState(false);

    Future<void> submit() async {
      final password = passwordController.text;
      if (password.isEmpty || isBusy.value) {
        return;
      }

      isBusy.value = true;
      final bool isUnlocked;
      try {
        isUnlocked = await ref.read(lockedFolderUnlockProvider).unlock(LockedFolderPassword(password));
      } catch (_) {
        if (context.mounted) {
          isBusy.value = false;
          errorText.value = context.t.error_title;
        }
        return;
      }
      if (!context.mounted) {
        return;
      }

      isBusy.value = false;
      if (!isUnlocked) {
        errorText.value = context.t.wrong_password;
        return;
      }

      isVerified.value = true;
      passwordController.clear();
      onSuccess(password);
    }

    return Form(
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: isVerified.value
                ? Icon(successIcon ?? Icons.lock_open_rounded, size: 64, color: Colors.green[300])
                : Icon(
                    icon ?? Icons.lock_outline_rounded,
                    size: 64,
                    color: errorText.value != null ? context.colorScheme.error : context.primaryColor,
                  ),
          ),
          const SizedBox(height: 36),
          SizedBox(
            width: context.width * 0.7,
            child: Text(
              description ?? context.t.unlock_with_password,
              style: context.textTheme.labelLarge!.copyWith(fontSize: 18),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: context.width * 0.7,
            child: TextField(
              key: const Key('locked_folder_password'),
              controller: passwordController,
              obscureText: true,
              autofocus: autoFocus,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onChanged: (_) => errorText.value = null,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: context.t.password,
                border: const OutlineInputBorder(),
                errorText: errorText.value,
              ),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: context.width * 0.7,
            child: FilledButton(onPressed: isBusy.value ? null : submit, child: Text(context.t.continue$)),
          ),
        ],
      ),
    );
  }
}
