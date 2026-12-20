import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/services/background_worker.service.dart';
import 'package:immich_mobile/domain/utils/background_sync.dart';
import 'package:immich_mobile/main.dart' as app;
import 'package:immich_mobile/platform/background_worker_api.g.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/bootstrap.dart';
import 'package:immich_mobile/wm_executor.dart';
import 'package:integration_test/integration_test.dart';

import 'test_utils/fake_immich_server.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  late Drift drift;
  late FakeImmichServer server;

  final poolSize = max(Platform.numberOfProcessors - 1, 8);

  setUpAll(() async {
    await app.initApp();
    final (dataController, _) = await Bootstrap.initDomain();
    drift = dataController.db;
    await BackgroundWorkerFgService(BackgroundWorkerFgHostApi()).disable();
  });

  setUp(() async {
    await workerManagerPatch.dispose();
    await workerManagerPatch.init(dynamicSpawning: true, isolatesCount: poolSize);
    expect(
      workerManagerPatch.pool.length,
      poolSize,
      reason: 'init was ignored: a straggler from the previous test re-warmed the pool',
    );
    server = await FakeImmichServer.start();
    await ApiService().resolveAndSetEndpoint(server.endpoint);
    await drift.delete(drift.userEntity).go();
  });

  tearDown(() async {
    await server.close();
    await workerManagerPatch.dispose();
  });

  testWidgets('a cancelled sync task does not clear the slot of the fresh task that superseded it', (tester) async {
    final manager = BackgroundSyncManager();

    unawaited(manager.syncRemote());
    await server
        .streamOpenedNth(1)
        .timeout(const Duration(seconds: 30), onTimeout: () => fail('first sync isolate never opened /sync/stream'));

    unawaited(manager.cancelResumeSyncs());
    unawaited(manager.syncRemote());
    await server
        .streamOpenedNth(2)
        .timeout(const Duration(seconds: 30), onTimeout: () => fail('fresh sync isolate never opened /sync/stream'));

    var thirdOpened = false;
    unawaited(server.streamOpenedNth(3).then((_) => thirdOpened = true));

    await Future.delayed(const Duration(milliseconds: 200));
    unawaited(manager.syncRemote());
    await Future.delayed(const Duration(seconds: 3));

    expect(
      thirdOpened,
      isFalse,
      reason: 'the cancelled task cleared the fresh task slot, so a redundant third sync started (#28082 clobber)',
    );
    expect(server.streamOpenCount, 2);
  });

  testWidgets('a cancelled sync does not report a false error to the status callbacks', (tester) async {
    final errors = <String>[];
    final manager = BackgroundSyncManager(onRemoteSyncError: errors.add);

    unawaited(manager.syncRemote());
    await server
        .streamOpenedNth(1)
        .timeout(const Duration(seconds: 30), onTimeout: () => fail('sync isolate never opened /sync/stream'));

    await manager.cancelResumeSyncs();
    await Future.delayed(const Duration(milliseconds: 100));

    expect(
      errors,
      isEmpty,
      reason: 'a cancelled task is not a real error; its CanceledError must not fire onRemoteSyncError',
    );
  });
}
