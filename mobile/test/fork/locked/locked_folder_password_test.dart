import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'locked: an account with a password unlocks with the password and never sees PIN setup',
    () {},
    skip: 'pending: slice 4',
  );

  test('locked: a wrong password is refused and the stored secret is deleted', () {}, skip: 'pending: slice 4');

  test('locked: after a password unlock Face ID can be enabled and unlocks next time', () {}, skip: 'pending: slice 4');

  test('locked: the stored password is deleted on logout', () {}, skip: 'pending: slice 4');

  test('locked: an account with no password keeps the PIN flow', () {}, skip: 'pending: slice 4');
}
