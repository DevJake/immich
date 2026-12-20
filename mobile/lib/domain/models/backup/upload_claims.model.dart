class UploadClaims {
  final Set<String> _handedOff = {};
  final Set<String> _inProcess = {};

  bool claimHandOff(String id) => !_inProcess.contains(id) && _handedOff.add(id);

  bool claimInProcess(String id) {
    if (_handedOff.contains(id)) {
      return false;
    }
    _inProcess.add(id);
    return true;
  }

  bool isHandedOff(String id) => _handedOff.contains(id);

  void syncHandedOff(Iterable<String> queuedIds) => _handedOff.addAll(queuedIds);

  void releaseHandOff(String id) => _handedOff.remove(id);

  void resetInProcess() => _inProcess.clear();

  void clear() {
    _handedOff.clear();
    _inProcess.clear();
  }
}
