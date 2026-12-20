enum LockedFolderUnlockMethod { password, pin }

sealed class LockedFolderSecret {
  const LockedFolderSecret();
}

final class LockedFolderPassword extends LockedFolderSecret {
  final String password;

  const LockedFolderPassword(this.password);
}

final class LockedFolderPin extends LockedFolderSecret {
  final String pin;

  const LockedFolderPin(this.pin);
}

class LockedFolderStatusUnavailable implements Exception {
  const LockedFolderStatusUnavailable();

  @override
  String toString() => 'The server did not return the session auth status';
}

abstract interface class LockedFolderUnlock {
  Future<LockedFolderUnlockMethod> unlockMethod();

  Future<bool> unlock(LockedFolderSecret secret);
}
