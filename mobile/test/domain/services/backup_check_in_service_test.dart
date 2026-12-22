import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/backup/backup_check_in.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/backup_check_in.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/repositories/backup_check_in_api.repository.dart';
import 'package:mocktail/mocktail.dart';

class MockBackupCheckInApiRepository extends Mock implements BackupCheckInApiRepository {}

void main() {
  late Drift db;
  late StoreService store;
  late MockBackupCheckInApiRepository repository;
  late DateTime now;
  late int waiting;
  late BackupDeviceState device;
  late DevicePermissionStatus permission;
  late BackupCheckInService sut;
  late List<BackupCheckIn> checkIns;

  setUpAll(() {
    registerFallbackValue(
      const BackupCheckIn(
        appVersion: '',
        lastUploadAt: null,
        waitingCount: 0,
        backgroundRefreshAvailable: true,
        lowPowerMode: false,
        photoAccess: PhotoAccessLevel.full,
      ),
    );
  });

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
    repository = MockBackupCheckInApiRepository();
    checkIns = [];
    when(
      () => repository.checkIn(any()),
    ).thenAnswer((invocation) async => checkIns.add(invocation.positionalArguments.first as BackupCheckIn));
    now = DateTime.utc(2026, 12, 20, 10);
    waiting = 12;
    device = (backgroundRefreshAvailable: true, lowPowerMode: false);
    permission = DevicePermissionStatus.granted;
    sut = BackupCheckInService(
      repository,
      store,
      visibleWaiting: (userId) async => userId == 'user' ? waiting : -1,
      privateWaiting: (userId) async => userId == 'user' ? 5 : -1,
      visibleRefused: (userId) async => userId == 'user' ? 2 : -1,
      visibleMissingVideo: (userId) async => userId == 'user' ? 3 : -1,
      deviceState: () async => device,
      photoPermission: () async => permission,
      appVersion: () async => '4.0.0',
      now: () => now,
    );
  });

  tearDown(() async {
    await store.dispose();
    await db.close();
  });

  List<BackupCheckIn> sent() => checkIns;

  test('check-in: sends the app version, last timeline upload, visible waiting count and device flags', () async {
    await sut.recordTimelineUpload();
    now = now.add(const Duration(minutes: 3));
    device = (backgroundRefreshAvailable: false, lowPowerMode: true);
    permission = DevicePermissionStatus.limited;

    await sut.checkIn('user');

    final checkIn = sent().single;
    expect(checkIn.appVersion, '4.0.0');
    expect(checkIn.lastUploadAt, DateTime.utc(2026, 12, 20, 10));
    expect(checkIn.waitingCount, 12);
    expect(checkIn.privateWaitingCount, 5);
    expect(checkIn.refusedCount, 2);
    expect(checkIn.missingVideoCount, 3);
    expect(checkIn.backgroundRefreshAvailable, isFalse);
    expect(checkIn.lowPowerMode, isTrue);
    expect(checkIn.photoAccess, PhotoAccessLevel.limited);
  });

  test('check-in: a phone that has never uploaded sends no last upload time', () async {
    await sut.checkIn('user');

    expect(sent().single.lastUploadAt, isNull);
  });

  test('check-in: sends at most one check-in every 15 minutes', () async {
    await sut.checkIn('user');
    now = now.add(const Duration(minutes: 14, seconds: 59));
    await sut.checkIn('user');
    expect(sent(), hasLength(1));

    now = now.add(const Duration(seconds: 1));
    await sut.checkIn('user');
    expect(sent(), hasLength(2));
  });

  test('check-in: a check-in that cannot be sent is dropped quietly', () async {
    when(() => repository.checkIn(any())).thenThrow(Exception('offline'));

    await expectLater(sut.checkIn('user'), completes);
  });

  test('check-in: one that could not be sent is tried again by the next run', () async {
    when(() => repository.checkIn(any())).thenThrow(Exception('offline'));
    await sut.checkIn('user');
    when(
      () => repository.checkIn(any()),
    ).thenAnswer((invocation) async => checkIns.add(invocation.positionalArguments.first as BackupCheckIn));

    now = now.add(const Duration(minutes: 1));
    await sut.checkIn('user');

    expect(sent(), hasLength(1));
  });

  test('check-in: a failing device lookup is dropped quietly and sends nothing', () async {
    sut = BackupCheckInService(
      repository,
      store,
      visibleWaiting: (_) async => waiting,
      privateWaiting: (_) async => 0,
      visibleRefused: (_) async => 0,
      visibleMissingVideo: (_) async => 0,
      deviceState: () async => throw Exception('no channel'),
      photoPermission: () async => permission,
      appVersion: () async => '4.0.0',
      now: () => now,
    );

    await expectLater(sut.checkIn('user'), completes);
    verifyNever(() => repository.checkIn(any()));
  });

  test('check-in: photo access is full, limited or denied', () {
    expect(PhotoAccessLevel.fromPermission(DevicePermissionStatus.granted), PhotoAccessLevel.full);
    expect(PhotoAccessLevel.fromPermission(DevicePermissionStatus.limited), PhotoAccessLevel.limited);
    expect(PhotoAccessLevel.fromPermission(DevicePermissionStatus.denied), PhotoAccessLevel.denied);
    expect(PhotoAccessLevel.fromPermission(DevicePermissionStatus.permanentlyDenied), PhotoAccessLevel.denied);
  });

  test('check-in: the last check-in time survives a new service, as a background wake starts one', () async {
    await sut.checkIn('user');
    final next = BackupCheckInService(
      repository,
      await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false),
      visibleWaiting: (_) async => waiting,
      privateWaiting: (_) async => 0,
      visibleRefused: (_) async => 0,
      visibleMissingVideo: (_) async => 0,
      deviceState: () async => device,
      photoPermission: () async => permission,
      appVersion: () async => '4.0.0',
      now: () => now.add(const Duration(minutes: 5)),
    );

    await next.checkIn('user');

    expect(store.tryGet(StoreKey.lastBackupCheckInAt), DateTime.utc(2026, 12, 20, 10));
    expect(sent(), hasLength(1));
  });
}
