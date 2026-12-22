import 'dart:async';
import 'dart:math';

import 'package:logging/logging.dart';

class BackupKeeper {
  BackupKeeper({required this._refresh, required this._backUp, required this._countWaiting});

  static const retryDelays = [Duration(minutes: 1), Duration(minutes: 2), Duration(minutes: 5)];
  static const idleDelay = Duration(minutes: 5);

  final Future<bool> Function() _refresh;
  final Future<void> Function() _backUp;
  final Future<int> Function() _countWaiting;
  final Logger _log = Logger('BackupKeeper');

  Object? _session;
  Timer? _timer;
  int _attempt = 0;
  int? _lastWaiting;

  void start() {
    stop();
    final session = Object();
    _session = session;
    _attempt = 0;
    _lastWaiting = null;
    _schedule(session, retryDelays.first);
  }

  void stop() {
    _session = null;
    _timer?.cancel();
    _timer = null;
  }

  void _schedule(Object session, Duration delay) {
    _timer = Timer(delay, () => unawaited(_check(session)));
  }

  Future<void> _check(Object session) async {
    int? waiting;
    try {
      final isRefreshed = await _refresh();
      if (isRefreshed && identical(session, _session)) {
        await _backUp();
      }
      waiting = await _countWaiting();
    } catch (error, stackTrace) {
      _log.warning('Could not continue the backup, trying again later', error, stackTrace);
    }
    if (!identical(session, _session)) {
      return;
    }
    _schedule(session, _nextDelay(waiting));
  }

  Duration _nextDelay(int? waiting) {
    final last = _lastWaiting;
    final hasProgress = waiting != null && last != null && waiting < last;
    _lastWaiting = waiting ?? last;
    if (waiting == 0) {
      _attempt = 0;
      return idleDelay;
    }
    _attempt = hasProgress ? 0 : min(_attempt + 1, retryDelays.length - 1);
    return retryDelays[_attempt];
  }
}
