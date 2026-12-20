import 'dart:async';

class AsyncMutex {
  Future _running = Future.value(null);
  int _enqueued = 0;

  // ignore: unused-code
  int get enqueued => _enqueued;

  Future<T> run<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _enqueued++;
    unawaited(
      _running.whenComplete(() {
        _enqueued--;
        completer.complete(Future<T>.sync(operation));
      }),
    );
    return _running = completer.future;
  }
}
