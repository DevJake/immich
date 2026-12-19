import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';

class FakeLockedFolderUnlock implements LockedFolderUnlock {
  LockedFolderUnlockMethod method;
  final Set<String> acceptedSecrets;
  final List<LockedFolderSecret> attempts = [];

  FakeLockedFolderUnlock({this.method = LockedFolderUnlockMethod.password, Set<String>? acceptedSecrets})
    : acceptedSecrets = acceptedSecrets ?? {};

  @override
  Future<LockedFolderUnlockMethod> unlockMethod() async => method;

  @override
  Future<bool> unlock(LockedFolderSecret secret) async {
    attempts.add(secret);
    return switch (secret) {
      LockedFolderPassword(:final password) =>
        method == LockedFolderUnlockMethod.password && acceptedSecrets.contains(password),
      LockedFolderPin(:final pin) => method == LockedFolderUnlockMethod.pin && acceptedSecrets.contains(pin),
    };
  }
}
