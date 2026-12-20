import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart' show VoidCallback;
import 'package:immich_mobile/widgets/photo_view/src/photo_view_scale_state.dart';
import 'package:immich_mobile/widgets/photo_view/src/utils/ignorable_change_notifier.dart';

typedef ScaleStateListener = void Function(double prevScale, double nextScale);

class PhotoViewScaleStateController {
  late final IgnorableValueNotifier<PhotoViewScaleState> _scaleStateNotifier = IgnorableValueNotifier(
    PhotoViewScaleState.initial,
  )..addListener(_scaleStateChangeListener);
  final StreamController<PhotoViewScaleState> _outputScaleStateCtrl = StreamController<PhotoViewScaleState>.broadcast()
    ..sink.add(PhotoViewScaleState.initial);

  bool _hasZoomedOutManually = false;

  Stream<PhotoViewScaleState> get outputScaleStateStream => _outputScaleStateCtrl.stream;

  PhotoViewScaleState prevScaleState = PhotoViewScaleState.initial;

  PhotoViewScaleState get scaleState => _scaleStateNotifier.value;

  set scaleState(PhotoViewScaleState newValue) {
    if (_scaleStateNotifier.value == newValue) {
      return;
    }

    if (newValue == PhotoViewScaleState.zoomedOut) {
      _hasZoomedOutManually = true;
    }

    if (newValue == PhotoViewScaleState.initial) {
      _hasZoomedOutManually = false;
    }

    prevScaleState = _scaleStateNotifier.value;
    _scaleStateNotifier.value = newValue;
  }

  bool get hasZoomedOutManually => _hasZoomedOutManually;

  bool get hasChanged => prevScaleState != scaleState;

  bool get isZooming => scaleState == PhotoViewScaleState.zoomedIn || scaleState == PhotoViewScaleState.zoomedOut;

  void dispose() {
    unawaited(_outputScaleStateCtrl.close());
    _scaleStateNotifier.dispose();
  }

  void setInvisibly(PhotoViewScaleState newValue) {
    if (_scaleStateNotifier.value == newValue) {
      return;
    }

    if (newValue == PhotoViewScaleState.zoomedOut) {
      _hasZoomedOutManually = true;
    }

    if (newValue == PhotoViewScaleState.initial) {
      _hasZoomedOutManually = false;
    }

    prevScaleState = _scaleStateNotifier.value;
    _scaleStateNotifier.updateIgnoring(newValue);
  }

  void _scaleStateChangeListener() {
    _outputScaleStateCtrl.sink.add(scaleState);
  }

  void addIgnorableListener(VoidCallback callback) {
    _scaleStateNotifier.addIgnorableListener(callback);
  }

  void removeIgnorableListener(VoidCallback callback) {
    _scaleStateNotifier.removeIgnorableListener(callback);
  }
}
