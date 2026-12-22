import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/data_controller.dart';
import 'package:immich_mobile/data/store.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart' as db_store;
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/main.dart' as app;
import 'package:immich_mobile/pages/common/tab_shell.page.dart';
import 'package:immich_mobile/pages/library/locked/pin_auth.page.dart';
import 'package:immich_mobile/presentation/pages/locked_folder.page.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/bootstrap.dart';
import 'package:integration_test/integration_test.dart';

import '../../../scripts/fork/e2e/app_store_342_replay.dart' as replay;
import 'e2e_server.dart';

const _foregroundUploadWorkers = 3;

final _t = StaticTranslations.instance;

(DataController, ApiService)? _domain;

Future<(DataController, ApiService)> _initDomainOnce() async => _domain ??= await Bootstrap.initDomain();

Future<String> _localAssetSummary() async {
  final (dataController, _) = await _initDomainOnce();
  final db = dataController.db;
  final rows = await db.select(db.localAssetEntity).get();
  return rows
      .map(
        (row) => '${row.name}(hidden ${row.isHidden}, safety net ${row.isSafetyNet}, hashed ${row.checksum != null})',
      )
      .join(', ');
}

Future<void> _pumpApp(WidgetTester tester, {required bool freshInstall}) async {
  await EasyLocalization.ensureInitialized();
  final (dataController, apiService) = await _initDomainOnce();
  if (freshInstall) {
    await db_store.Store.clear();
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: Store.overrideWith(dataController: dataController, apiService: apiService),
      child: const app.MainWidget(),
    ),
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(minutes: 2),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!tester.any(finder)) {
    if (DateTime.now().isAfter(deadline)) {
      final onScreen = tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).nonNulls.toSet();
      fail('${reason ?? 'timed out waiting for $finder'}; on screen: $onScreen');
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _logInThroughTheLoginForm(WidgetTester tester) async {
  await _pumpUntil(tester, find.text(_t.next), reason: 'the server URL step of the login form never appeared');
  const apiEndpoint = '${E2eConfig.server}/api';
  await tester.enterText(find.byType(TextField).first, apiEndpoint);
  await tester.pump();
  for (var attempt = 1; attempt <= 3 && !tester.any(find.text(_t.login)); attempt++) {
    await tester.tap(find.text(_t.next));
    await _appears(tester, find.text(_t.login), const Duration(seconds: 20));
  }
  await _pumpUntil(
    tester,
    find.text(_t.login),
    timeout: const Duration(seconds: 1),
    reason: 'the e2e server was not accepted by the login form',
  );
  final savedEndpoint = db_store.Store.tryGet(StoreKey.serverEndpoint);
  if (savedEndpoint != apiEndpoint) {
    fail('the login form saved the server endpoint "$savedEndpoint" instead of "$apiEndpoint"');
  }
  final attempts = <String>[];
  for (var attempt = 1; attempt <= 3; attempt++) {
    await tester.pump(const Duration(seconds: 1));
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), E2eConfig.email);
    await tester.enterText(fields.at(1), E2eConfig.password);
    await tester.pump();
    final entered = tester.widget<TextField>(fields.at(0)).controller?.text;
    await tester.testTextInput.receiveAction(TextInputAction.go);
    if (await _appears(tester, find.byType(TabShellPage), const Duration(seconds: 45))) {
      if (attempt > 1) {
        debugPrint('E2E login needed $attempt submissions: $attempts');
      }
      return;
    }
    final onScreen = tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).nonNulls.toSet();
    attempts.add('attempt $attempt with email field "$entered" left $onScreen');
  }
  fail('login through the form did not reach the main tabs: $attempts');
}

Future<bool> _appears(WidgetTester tester, Finder finder, Duration timeout) async {
  final deadline = DateTime.now().add(timeout);
  while (!tester.any(finder)) {
    if (DateTime.now().isAfter(deadline)) {
      return false;
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
  return true;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  late SeedExpectations seed;
  late E2eServer truth;

  setUpAll(() async {
    if (!E2eConfig.isConfigured) {
      fail('run through scripts/fork/e2e: the E2E_SERVER, E2E_USER_* and E2E_ADMIN_* defines are missing');
    }
    seed = SeedExpectations.fromSeed(E2eConfig.plan, E2eConfig.report);
    await app.initApp();
  });

  setUp(() async => truth = await E2eServer.adminViewingAsUser());

  tearDown(() => truth.close());

  Future<Map<String, ServerAsset>> serverAssetsByFile() async {
    final assets = await truth.assetsInEveryVisibility();
    return {for (final asset in assets) asset.file: asset};
  }

  Future<Map<String, Set<String>>> albumContents() async {
    final ids = await truth.albumIdsByName();
    return {
      for (final MapEntry(key: name, value: id) in ids.entries)
        name: {for (final asset in await truth.assets(albumId: id)) asset.file},
    };
  }

  bool albumsMirrored(Map<String, Set<String>> albums) => seed.albums.entries.every(
    (album) => albums.containsKey(album.key) && albums[album.key]!.containsAll(album.value),
  );

  testWidgets('e2e: a fresh install backs up every seeded asset with no configuration', (tester) async {
    await _pumpApp(tester, freshInstall: true);
    await _logInThroughTheLoginForm(tester);

    final onServer = await eventually(
      serverAssetsByFile,
      (byFile) => byFile.keys.toSet().containsAll(seed.allFiles),
      timeout: const Duration(minutes: 6),
    );

    expect(
      onServer.keys.toSet().intersection(seed.allFiles),
      seed.allFiles,
      reason: 'seeded assets missing: $onServer; on the phone: ${await _localAssetSummary()}',
    );
    expect(SettingsRepository.instance.appConfig.backup.enabled, isTrue);
    final all = await truth.assetsInEveryVisibility();
    expect(all.where((asset) => seed.allFiles.contains(asset.file)).length, seed.allFiles.length);
    for (final file in seed.timelineFiles) {
      expect(onServer[file]!.visibility, 'timeline', reason: '$file should be in the timeline');
    }

    final backedUp = DateTime.now();
    await eventually(albumContents, albumsMirrored, timeout: const Duration(minutes: 10));
    debugPrint('E2E albums mirrored ${DateTime.now().difference(backedUp).inSeconds}s after the backup finished');
  }, timeout: const Timeout(Duration(minutes: 25)));

  test(
    'e2e: every seeded user album exists on the server with the right assets',
    timeout: const Timeout(Duration(minutes: 5)),
    () async {
      final expectedNames = seed.albums.keys.toSet();
      final albums = await eventually(albumContents, albumsMirrored, timeout: const Duration(minutes: 2));

      expect(albums.keys.toSet(), expectedNames, reason: 'only device user albums are mirrored, never smart albums');
      for (final MapEntry(key: name, value: files) in seed.albums.entries) {
        expect(albums[name], files, reason: 'album $name');
      }
    },
  );

  test(
    'e2e: the hidden asset is uploaded first and only to the locked folder',
    timeout: const Timeout(Duration(minutes: 5)),
    () async {
      final all = await truth.assetsInEveryVisibility();
      final byFile = {for (final asset in all) asset.file: asset};
      for (final file in seed.lockedFiles) {
        final copies = all.where((asset) => asset.file == file).toList();
        expect(copies, hasLength(1), reason: '$file must exist once on the server');
        final locked = copies.single;
        expect(locked.visibility, 'locked');
        expect(await truth.albumIdsContaining(locked.id), isEmpty, reason: '$file must be in no album');

        final others = seed.allFiles.difference(seed.lockedFiles).map((other) => byFile[other]!).toList();
        final earlier = others.where((other) => other.createdAt.isBefore(locked.createdAt)).toList();
        expect(
          earlier.length,
          lessThan(_foregroundUploadWorkers),
          reason: 'only the other first-wave uploads may finish before the locked asset: $earlier',
        );
        for (final file in seed.safetyNetFiles) {
          expect(byFile[file]!.createdAt.isAfter(locked.createdAt), isTrue, reason: '$file uploaded before $locked');
        }

        final owner = await E2eServer.login();
        try {
          await owner.unlockWithPassword();
          expect(
            await owner.lockedTimelineAssetIds(),
            isNot(contains(locked.id)),
            reason: 'a device import must not show in the owner\'s own locked folder',
          );
          expect(
            await truth.lockedTimelineAssetIds(),
            contains(locked.id),
            reason: 'admin view-as sees device imports',
          );
        } finally {
          owner.close();
        }
      }
    },
  );

  test(
    'e2e: a burst\'s non-picked frames are on the server as safety-net assets only',
    timeout: const Timeout(Duration(minutes: 5)),
    () async {
      expect(
        seed.safetyNetFiles,
        isNotEmpty,
        reason: 'PhotoKit formed no burst from the seeded frames: ${E2eConfig.report['assets']}',
      );
      expect(seed.burstRepresentativeFiles, hasLength(1));

      final all = await truth.assetsInEveryVisibility();
      final timeline = {for (final asset in await truth.assets(visibility: 'timeline')) asset.file};
      for (final file in seed.safetyNetFiles) {
        final copies = all.where((asset) => asset.file == file).toList();
        expect(
          copies,
          hasLength(1),
          reason: '$file must exist once on the server; on the phone: ${await _localAssetSummary()}',
        );
        expect(copies.single.visibility, 'hidden', reason: '$file is a safety-net asset');
        expect(timeline, isNot(contains(file)));
        expect(await truth.albumIdsContaining(copies.single.id), isEmpty, reason: '$file must be in no album');
      }
      for (final file in seed.burstRepresentativeFiles) {
        expect(all.singleWhere((asset) => asset.file == file).visibility, 'timeline');
      }
    },
  );

  testWidgets('e2e: the locked folder unlocks with the account password', (tester) async {
    await _pumpApp(tester, freshInstall: false);
    await _pumpUntil(tester, find.byType(TabShellPage), reason: 'the logged-in app did not reach the main tabs');

    final libraryTab = find.byIcon(Icons.space_dashboard_outlined).hitTestable();
    await _pumpUntil(tester, libraryTab, reason: 'the Library tab never became tappable');
    await tester.tap(libraryTab);
    await tester.pump(const Duration(seconds: 1));
    final lockedFolderTile = find.text(_t.locked_folder).hitTestable();
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!tester.any(lockedFolderTile) && DateTime.now().isBefore(deadline)) {
      final visibleList = find.byType(Scrollable).hitTestable();
      if (tester.any(visibleList)) {
        await tester.drag(visibleList.first, const Offset(0, -250), warnIfMissed: false);
      }
      await tester.pump(const Duration(milliseconds: 500));
    }
    if (!tester.any(lockedFolderTile)) {
      final onScreen = tester.widgetList<Text>(find.byType(Text).hitTestable()).map((text) => text.data).nonNulls;
      fail('the Library tab shows no locked folder entry; on screen: ${onScreen.toSet()}');
    }
    await tester.tap(lockedFolderTile.first);
    await tester.pump();

    final passwordField = find.byKey(const Key('locked_folder_password'));
    await _pumpUntil(tester, passwordField, reason: 'the locked folder did not ask for the account password');
    expect(tester.widget<TextField>(passwordField).obscureText, isTrue);
    expect(find.text(_t.unlock_with_password), findsOneWidget);

    await tester.enterText(passwordField, E2eConfig.password);
    await tester.pump();
    await tester.tap(find.text(_t.continue$));

    final appSession = await E2eServer.login(token: db_store.Store.get(StoreKey.accessToken));
    try {
      final deadline = DateTime.now().add(const Duration(minutes: 1));
      while (!tester.any(find.byType(LockedFolderPage)) && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      final status = await appSession.authStatus();
      final onScreen = tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).nonNulls.toSet();
      final router = tester.element(find.byType(TabShellPage, skipOffstage: false)).router.root;
      final stack = router.stackData.map((route) => route.name).toList();
      final pinPages = find.byType(PinAuthPage, skipOffstage: false).evaluate().length;
      final verified = tester.any(find.byIcon(Icons.lock_open_rounded));
      expect(
        tester.any(find.byType(LockedFolderPage)),
        isTrue,
        reason:
            'the password did not open the locked folder; app session $status; route stack $stack; '
            'pin pages $pinPages; form verified $verified; on screen: $onScreen',
      );
      expect(status['isElevated'], isTrue);
    } finally {
      appSession.close();
    }
  });

  test(
    'e2e: the App Store 3.4.2 request replay passes with safety-net assets present',
    timeout: const Timeout(Duration(minutes: 5)),
    () async {
      final hidden = await truth.assets(visibility: 'hidden');
      final locked = await truth.assets(visibility: 'locked');
      final safetyNet = hidden.where((asset) => seed.safetyNetFiles.contains(asset.file)).toList();
      expect(safetyNet, isNotEmpty, reason: 'no safety-net asset is present for the replay');
      expect(locked, isNotEmpty, reason: 'no locked asset is present for the replay');

      final report = await replay.AppStore342Replay(
        server: Uri.parse(E2eConfig.server),
        email: E2eConfig.email,
        password: E2eConfig.password,
        safetyNetAssetIds: {for (final asset in safetyNet) asset.id},
      ).run();

      debugPrint(report.toString());
      expect(report.failures, isEmpty, reason: report.toString());
      expect(report.hiddenAssetIdsInStream, containsAll(hidden.map((asset) => asset.id)));
    },
  );
}
