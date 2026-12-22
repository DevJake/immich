class UploadClaims {
  UploadClaims({this._now = DateTime.now});

  static const answeredFor = Duration(hours: 6);

  final DateTime Function() _now;
  final Set<String> _handedOff = {};
  final Set<String> _inProcess = {};
  final Map<String, ({String? checksum, DateTime at})> _answered = {};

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

  void markAnswered(String id, String? checksum) => _answered[id] = (checksum: checksum, at: _now());

  bool isAnswered(String id, String? checksum) {
    final answered = _answered[id];
    return answered != null && answered.checksum == checksum && _now().difference(answered.at) < answeredFor;
  }

  void clear() {
    _handedOff.clear();
    _inProcess.clear();
    _answered.clear();
  }
}
