import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';

import 'generated/schema.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  test('v37 to v38 keeps existing local assets visible and albums as user albums', () async {
    final schema = await verifier.schemaAt(37);
    schema.rawDatabase.execute('''
      INSERT INTO local_album_entity (id, name, backup_selection) VALUES ('album-1', 'Camera', 0);
      INSERT INTO local_asset_entity (id, name, type, created_at, updated_at) VALUES ('asset-1', 'a.jpg', 1, '2026-07-24T10:00:00.000Z', '2026-07-24T10:00:00.000Z');
    ''');

    final db = Drift(schema.newConnection());
    await verifier.migrateAndValidate(db, 38);

    final asset = await (db.select(db.localAssetEntity)..where((a) => a.id.equals('asset-1'))).getSingle();
    expect((asset.isHidden, asset.isSafetyNet), (false, false));

    final album = await (db.select(db.localAlbumEntity)..where((a) => a.id.equals('album-1'))).getSingle();
    expect(album.kind, LocalAlbumKind.user);
    await db.close();
  });
}
