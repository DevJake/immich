import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';

enum UploadFailureReason {
  assetNotFound('asset not found'),
  network('network'),
  server('server'),
  quota('quota'),
  tooLarge('too large'),
  noFreeSpace('too large for free space'),
  motionRefused('live photo video refused'),
  failed('upload failed');

  const UploadFailureReason(this.label);

  final String label;

  static const _networkErrors = ['SocketException', 'ClientException', 'TimeoutException', 'HandshakeException'];

  static UploadFailureReason fromUploadError(String message, {required Set<String> assetNotFoundMessages}) {
    if (assetNotFoundMessages.contains(message)) {
      return assetNotFound;
    }
    if (message == 'Quota has been exceeded!') {
      return quota;
    }
    if (message.startsWith('Error(413)')) {
      return tooLarge;
    }
    if (_networkErrors.any(message.contains)) {
      return network;
    }
    return failed;
  }
}

class PrivateUploadFailureCounts {
  const PrivateUploadFailureCounts({required this.locked, required this.safetyNet, required this.reasons});

  final int locked;
  final int safetyNet;
  final Map<String, int> reasons;

  int get total => locked + safetyNet;
}

class PrivateUploadFailures {
  final Map<String, ({UploadVisibility visibility, UploadFailureReason reason})> _byAsset = {};

  bool get isEmpty => _byAsset.isEmpty;

  void add(String assetId, UploadVisibility visibility, UploadFailureReason reason) {
    if (visibility == UploadVisibility.timeline) {
      return;
    }
    _byAsset[assetId] = (visibility: visibility, reason: reason);
  }

  void succeed(String assetId) => _byAsset.remove(assetId);

  Set<String> get assetIds => _byAsset.keys.toSet();

  void discard(Set<String> assetIds) => assetIds.forEach(_byAsset.remove);

  PrivateUploadFailureCounts countsOf(Set<String> assetIds) {
    final failures = [
      for (final MapEntry(key: assetId, value: failure) in _byAsset.entries)
        if (assetIds.contains(assetId)) failure,
    ];
    final reasons = <String, int>{};
    for (final failure in failures) {
      reasons.update(failure.reason.label, (count) => count + 1, ifAbsent: () => 1);
    }
    return PrivateUploadFailureCounts(
      locked: failures.where((failure) => failure.visibility == UploadVisibility.locked).length,
      safetyNet: failures.where((failure) => failure.visibility == UploadVisibility.safetyNet).length,
      reasons: reasons,
    );
  }
}
