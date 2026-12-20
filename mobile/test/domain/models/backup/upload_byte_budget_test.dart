import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/backup/upload_byte_budget.model.dart';

void main() {
  const gib = 1 << 30;
  const mib = 1 << 20;

  test('a queued upload costs twice its file size in temporary storage', () {
    expect(UploadByteBudget.tmpCost(300 * mib), 600 * mib);
  });

  test('the budget is the ceiling when free space is plentiful', () {
    expect(UploadByteBudget.within(2 * gib, freeBytes: 100 * gib).limit, 2 * gib);
  });

  test('the budget shrinks to half the free space left above the reserve', () {
    final budget = UploadByteBudget.within(4 * gib, freeBytes: UploadByteBudget.freeSpaceReserve + 2 * gib);

    expect(budget.limit, gib);
  });

  test('no budget when free space is below the reserve', () {
    final budget = UploadByteBudget.within(4 * gib, freeBytes: UploadByteBudget.freeSpaceReserve - 1);

    expect(budget.limit, 0);
    expect(budget.wantsMore(0), isFalse);
    expect(budget.admits(0, 1), isFalse);
  });

  test('unknown free space falls back to a small budget', () {
    expect(UploadByteBudget.within(4 * gib, freeBytes: null).limit, UploadByteBudget.unknownFreeSpaceCeiling);
  });

  test('tops up only once the queue has drained to half the budget', () {
    const budget = UploadByteBudget(gib);

    expect(budget.wantsMore(0), isTrue);
    expect(budget.wantsMore(gib ~/ 2), isTrue);
    expect(budget.wantsMore(gib ~/ 2 + 1), isFalse);
  });

  test('admits uploads while the queue stays within the budget', () {
    const budget = UploadByteBudget(gib);

    expect(budget.admits(gib - 10, 10), isTrue);
    expect(budget.admits(gib - 10, 11), isFalse);
  });

  test('admits one oversized upload into an empty queue so a large video still moves', () {
    const budget = UploadByteBudget(gib, headroom: 10 * gib);

    expect(budget.admits(0, 3 * gib), isTrue);
    expect(budget.admits(1, 3 * gib), isFalse);
  });

  test('never admits an upload larger than the free space headroom', () {
    final budget = UploadByteBudget.within(gib, freeBytes: UploadByteBudget.freeSpaceReserve + 4 * gib);

    expect(budget.admits(0, 5 * gib), isFalse);
  });
}
