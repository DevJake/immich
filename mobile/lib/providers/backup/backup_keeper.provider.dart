import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/backup_keeper.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';

const _hashingHeadStart = Duration(seconds: 30);

final backupKeeperProvider = Provider<BackupKeeper>((ref) {
  final keeper = BackupKeeper(
    refresh: () async {
      if (!ref.read(authProvider).isAuthenticated) {
        return false;
      }
      final backgroundSync = ref.read(backgroundSyncProvider);
      await backgroundSync.syncLocal();
      if (!await backgroundSync.syncRemote()) {
        return false;
      }
      await backgroundSync.hashAssets().timeout(_hashingHeadStart, onTimeout: () {});
      return true;
    },
    backUp: () async {
      final user = Store.tryGet(StoreKey.currentUser);
      if (user == null || !ref.read(appConfigProvider).backup.enabled) {
        return;
      }
      unawaited(ref.read(backupProvider.notifier).continueForegroundBackup(user.id));
      await ref.read(backgroundSyncProvider).syncLinkedAlbum();
    },
    countWaiting: () async {
      final user = Store.tryGet(StoreKey.currentUser);
      return user == null ? 0 : ref.read(driftProvider).backupRepository.countWaiting(user.id);
    },
  );
  ref.onDispose(keeper.stop);
  return keeper;
});
