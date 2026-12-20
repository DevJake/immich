import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';

void main() {
  group('SettingsKey', () {
    for (final key in SettingsKey.values) {
      final defaultValue = defaultConfig.read(key);
      if (defaultValue == null) {
        continue;
      }
      test('verify codec for $key', () {
        final encoded = key.encode(defaultValue);
        final decoded = key.decode(encoded);
        expect(decoded, defaultValue, reason: 'round-trip failed for ${key.name}');
      });
    }
  });
}
