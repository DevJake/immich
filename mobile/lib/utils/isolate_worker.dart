// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:isolate';

import 'package:worker_manager/src/scheduling/task.dart';
import 'package:worker_manager/src/worker/cancel_request.dart';
import 'package:worker_manager/src/worker/result.dart';

typedef GentleExecution<R> = FutureOr<R> Function(Completer<void> onCancel);

class _Shutdown {
  const _Shutdown();
}

class IsolateWorker {
  IsolateWorker();

  Isolate? _isolate;
  RawReceivePort? _receivePort;
  SendPort? _sendPort;
  Completer<void>? _sendPortReceived;
  Completer? _result;

  String? taskId;

  bool get initialized => _sendPortReceived?.isCompleted ?? false;

  bool get initializing {
    final sendPortReceived = _sendPortReceived;
    return sendPortReceived != null && !sendPortReceived.isCompleted;
  }

  Future<void> initialize() async {
    final sendPortReceived = _sendPortReceived = Completer<void>();
    final receivePort = _receivePort = RawReceivePort();
    receivePort.handler = (Object message) {
      if (message is SendPort) {
        _sendPort = message;
        sendPortReceived.complete();
      } else if (message is ResultSuccess) {
        _result?.complete(message.value);
        _afterTask();
      } else if (message is ResultError) {
        _result?.completeError(message.error, message.stackTrace);
        _afterTask();
      }
    };
    _isolate = await Isolate.spawn(_isolateEntry, receivePort.sendPort, errorsAreFatal: false);
    await sendPortReceived.future;
  }

  Future<R> work<R>(Task<R> task) async {
    taskId = task.id;
    final result = _result = Completer();
    _sendPort!.send(task.execution);
    return await (result.future as Future<R>);
  }

  void cancelGentle() => _sendPort?.send(CancelRequest());

  Future<void> shutdown() async {
    final sendPortReceived = _sendPortReceived;
    if (sendPortReceived != null && !sendPortReceived.isCompleted) {
      await sendPortReceived.future;
    }

    final isolate = _isolate;
    final receivePort = _receivePort;
    final sendPort = _sendPort;
    if (isolate == null || receivePort == null || sendPort == null) {
      return;
    }
    _isolate = null;
    _sendPort = null;
    _sendPortReceived = null;

    final exited = Completer<void>();
    final exitPort = RawReceivePort();
    exitPort.handler = (_) {
      if (!exited.isCompleted) {
        exited.complete();
      }
      exitPort.close();
    };
    isolate.addOnExitListener(exitPort.sendPort);
    sendPort.send(const _Shutdown());
    await exited.future;
    receivePort.close();
  }

  void _afterTask() {
    taskId = null;
    _result = null;
  }

  static void _isolateEntry(SendPort sendPort) {
    final receivePort = RawReceivePort();
    sendPort.send(receivePort.sendPort);
    Completer<void>? onCancel;
    void cancel() {
      if (onCancel?.isCompleted == false) {
        onCancel!.complete();
      }
    }

    var shuttingDown = false;
    var running = false;
    receivePort.handler = (message) async {
      if (message is _Shutdown) {
        shuttingDown = true;
        cancel();
        if (!running) {
          Isolate.exit();
        }
        return;
      }
      if (message is CancelRequest) {
        cancel();
        return;
      }
      final execution = message as GentleExecution;
      onCancel = Completer<void>();
      running = true;
      Result result;
      try {
        result = ResultSuccess(await execution(onCancel!));
      } catch (error, stackTrace) {
        result = ResultError(error, stackTrace);
      } finally {
        onCancel = null;
        running = false;
      }
      if (shuttingDown) {
        Isolate.exit(sendPort, result);
      }
      sendPort.send(result);
    };
  }
}
