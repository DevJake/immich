import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/domain/services/locked_folder_unlock.service.dart';
import 'package:immich_mobile/infrastructure/repositories/session_auth_api.repository.dart';
import 'package:immich_mobile/providers/api.provider.dart';

final sessionAuthApiRepositoryProvider = Provider(
  (ref) => SessionAuthApiRepository(ref.watch(apiServiceProvider).authenticationApi),
);

final lockedFolderUnlockProvider = Provider<LockedFolderUnlock>(
  (ref) => LockedFolderUnlockService(ref.watch(sessionAuthApiRepositoryProvider)),
);

final lockedFolderUnlockMethodProvider = FutureProvider.autoDispose<LockedFolderUnlockMethod>(
  (ref) => ref.watch(lockedFolderUnlockProvider).unlockMethod(),
);
