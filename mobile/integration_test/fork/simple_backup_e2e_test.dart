import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('e2e: a fresh install backs up every seeded asset with no configuration', () {}, skip: 'pending: slice 6');

  test('e2e: every seeded user album exists on the server with the right assets', () {}, skip: 'pending: slice 6');

  test('e2e: the hidden asset is uploaded first and only to the locked folder', () {}, skip: 'pending: slice 6');

  test(
    'e2e: a burst\'s non-picked frames are on the server as safety-net assets only',
    () {},
    skip: 'pending: slice 6',
  );

  test('e2e: the locked folder unlocks with the account password', () {}, skip: 'pending: slice 6');

  test(
    'e2e: the App Store 3.4.2 request replay passes with safety-net assets present',
    () {},
    skip: 'pending: slice 6',
  );
}
