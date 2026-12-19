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

abstract interface class LockedFolderUnlock {
  Future<LockedFolderUnlockMethod> unlockMethod();

  Future<bool> unlock(LockedFolderSecret secret);
}

class UnbuiltLockedFolderUnlock implements LockedFolderUnlock {
  const UnbuiltLockedFolderUnlock();

  @override
  Future<LockedFolderUnlockMethod> unlockMethod() =>
      throw UnimplementedError('LockedFolderUnlock.unlockMethod is built in IMF-007 slice 4');

  @override
  Future<bool> unlock(LockedFolderSecret secret) =>
      throw UnimplementedError('LockedFolderUnlock.unlock is built in IMF-007 slice 4');
}
