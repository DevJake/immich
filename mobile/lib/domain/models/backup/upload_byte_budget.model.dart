import 'dart:math';

class UploadByteBudget {
  static const int _mebibyte = 1 << 20;
  static const int _gibibyte = 1 << 30;
  static const int handOffCeiling = 2 * _gibibyte;
  static const int refreshCeiling = _gibibyte;
  static const int processingCeiling = 4 * _gibibyte;
  static const int freeSpaceReserve = 2 * _gibibyte;
  static const int unknownFreeSpaceCeiling = 512 * _mebibyte;
  static const int tmpCopiesPerUpload = 2;

  const UploadByteBudget(this.limit, {this.headroom});

  factory UploadByteBudget.within(int ceiling, {required int? freeBytes}) {
    if (freeBytes == null) {
      return UploadByteBudget(min(ceiling, unknownFreeSpaceCeiling));
    }
    final headroom = max(0, freeBytes - freeSpaceReserve);
    return UploadByteBudget(min(ceiling, headroom ~/ 2), headroom: headroom);
  }

  final int limit;
  final int? headroom;

  static int tmpCost(int fileBytes) => fileBytes * tmpCopiesPerUpload;

  bool wantsMore(int queuedCost) => limit > 0 && queuedCost <= limit ~/ 2;

  bool admits(int queuedCost, int nextCost) {
    if (limit <= 0) {
      return false;
    }
    if (queuedCost == 0) {
      return nextCost <= (headroom ?? nextCost);
    }
    return queuedCost + nextCost <= limit;
  }
}
