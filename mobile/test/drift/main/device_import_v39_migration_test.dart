import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';

import 'generated/schema.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  test('v38 to v39 adds an empty device-import marker table that cascades with its asset', () async {
    final schema = await verifier.schemaAt(38);
    schema.rawDatabase.execute('''
      INSERT INTO user_entity (id, name, email) VALUES ('user-1', 'User', 'u@example.com');
      INSERT INTO remote_asset_entity (id, name, type, created_at, updated_at, checksum, is_favorite, owner_id, visibility, is_edited)
        VALUES ('asset-1', 'a.jpg', 1, '2026-07-24T10:00:00.000Z', '2026-07-24T10:00:00.000Z', 'AAA', 0, 'user-1', 3, 0);
    ''');

    final db = Drift(schema.newConnection());
    await verifier.migrateAndValidate(db, 39);

    expect(await db.remoteAssetDeviceImportEntity.select().get(), isEmpty);
    await db.customStatement("INSERT INTO remote_asset_device_import_entity (asset_id) VALUES ('asset-1')");
    await db.customStatement("DELETE FROM remote_asset_entity WHERE id = 'asset-1'");
    expect(await db.remoteAssetDeviceImportEntity.select().get(), isEmpty);
    await db.close();
  });
}
