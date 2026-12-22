import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/platform/network_api.g.dart';
import 'package:immich_mobile/services/api.service.dart';

void main() {
  const channel = 'dev.flutter.pigeon.immich_mobile.NetworkApi.setRequestHeaders';
  final sentTokens = <Object?>[];
  late Drift db;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMessageHandler(channel, (
      message,
    ) async {
      final arguments = NetworkApi.pigeonChannelCodec.decodeMessage(message)! as List<Object?>;
      sentTokens.add(arguments.last);
      return NetworkApi.pigeonChannelCodec.encodeMessage(<Object?>[null]);
    });
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db));
    await SettingsRepository.ensureInitialized(db);
    NetworkRepository.client = MockClient((_) async => Response('', 404));
  });

  tearDown(() async {
    sentTokens.clear();
    await Store.clear();
  });

  tearDownAll(() async {
    debugDefaultTargetPlatformOverride = null;
    await db.close();
  });

  test('a restart gives the network session its login back even when the cookie store lost it', () async {
    await Store.put(StoreKey.serverEndpoint, 'https://immich.test/api');
    await Store.put(StoreKey.accessToken, 'stored-token');

    await ApiService().updateHeaders();

    expect(sentTokens, ['stored-token']);
  });

  test('nothing is signed in before the first login', () async {
    await Store.put(StoreKey.serverEndpoint, 'https://immich.test/api');

    await ApiService().updateHeaders();

    expect(sentTokens, [null]);
  });
}
