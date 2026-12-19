import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reconcile: a device-hidden asset already on the server is moved to locked', () {}, skip: 'pending: slice 2');

  test(
    'reconcile: a safety-net asset that appears in a registered album is moved to timeline without re-upload',
    () {},
    skip: 'pending: slice 2',
  );

  test('reconcile: a locked server asset un-hidden on the device stays locked', () {}, skip: 'pending: slice 2');
}
