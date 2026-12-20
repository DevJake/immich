import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:logging/logging.dart';

final backUpNowAvailableProvider = FutureProvider.autoDispose<bool>((ref) async {
  try {
    return await ref.watch(backgroundWorkerFgServiceProvider).canBackUpNow();
  } catch (_) {
    return false;
  }
}, dependencies: [backgroundWorkerFgServiceProvider]);

class BackUpNowButton extends ConsumerWidget {
  const BackUpNowButton({super.key});

  Future<void> _backUpNow(WidgetRef ref) async {
    try {
      await ref.read(backgroundWorkerFgServiceProvider).backUpNow();
    } catch (error, stackTrace) {
      Logger(
        'BackUpNowButton',
      ).warning("iOS refused the continued backup task, backing up in the app", error, stackTrace);
      return;
    }
    ref.read(backupProvider.notifier).stopForegroundBackup(reason: "the backup moving to an iOS continued task");
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available = ref.watch(backUpNowAvailableProvider).value ?? false;
    if (!available) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        onPressed: () => _backUpNow(ref),
        icon: const Icon(Icons.cloud_upload_outlined),
        label: Text(context.t.backup_back_up_now),
      ),
    );
  }
}
