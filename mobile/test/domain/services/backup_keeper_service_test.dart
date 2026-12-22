import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/backup_keeper.service.dart';

class _Server {
  bool isUp = true;
  int waiting = 100;
  int perPass = 10;
  int passes = 0;

  Future<bool> refresh() async => isUp;

  Future<void> backUp() async {
    passes++;
    waiting = (waiting - perPass).clamp(0, waiting);
  }

  Future<int> countWaiting() async => waiting;
}

void main() {
  late _Server server;
  late BackupKeeper keeper;

  setUp(() {
    server = _Server();
    keeper = BackupKeeper(refresh: server.refresh, backUp: server.backUp, countWaiting: server.countWaiting);
  });

  test('keeps passing until nothing waits', () {
    fakeAsync((async) {
      keeper.start();
      async.elapse(const Duration(minutes: 15));

      expect(server.waiting, 0);
      keeper.stop();
    });
  });

  test('catches up within minutes of a long outage', () {
    fakeAsync((async) {
      server.isUp = false;
      server.perPass = 100;
      keeper.start();
      async.elapse(const Duration(hours: 8));
      expect(server.waiting, 100);

      server.isUp = true;
      async.elapse(const Duration(minutes: 5));

      expect(server.waiting, 0);
      keeper.stop();
    });
  });

  test('survives a check that throws', () {
    fakeAsync((async) {
      var calls = 0;
      keeper = BackupKeeper(
        refresh: () async => calls++ == 0 ? throw StateError('database is locked') : true,
        backUp: server.backUp,
        countWaiting: server.countWaiting,
      );
      keeper.start();
      async.elapse(const Duration(minutes: 5));

      expect(server.passes, greaterThan(0));
      keeper.stop();
    });
  });

  test('slows down while passes get nowhere', () {
    fakeAsync((async) {
      server.perPass = 0;
      keeper.start();
      async.elapse(const Duration(hours: 1));

      expect(server.passes, inInclusiveRange(11, 14));
      keeper.stop();
    });
  });

  test('a stop during a check leaves nothing scheduled', () {
    fakeAsync((async) {
      keeper = BackupKeeper(
        refresh: () => Future.delayed(const Duration(seconds: 10), () => true),
        backUp: server.backUp,
        countWaiting: server.countWaiting,
      );
      keeper.start();
      async.elapse(const Duration(seconds: 65));
      keeper.stop();
      async.elapse(const Duration(hours: 1));

      expect(server.passes, 0);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
