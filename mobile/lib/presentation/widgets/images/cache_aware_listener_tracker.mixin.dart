import 'package:flutter/painting.dart';

mixin CacheAwareListenerTrackerMixin on ImageStreamCompleter {
  void Function()? _onLastListenerRemoved;
  final _listeners = <ImageStreamListener>[];
  bool _hadInitialImage = false;
  bool _hasIgnoredFirstSyncRemoval = false;
  ImageStreamListener? _cacheListener;
  bool _hasIdentifiedCacheListener = false;

  void setupListenerTracking({required bool hadInitialImage, void Function()? onLastListenerRemoved}) {
    _hadInitialImage = hadInitialImage;
    _onLastListenerRemoved = onLastListenerRemoved;
  }

  @override
  void addListener(ImageStreamListener listener) {
    if (!_hasIdentifiedCacheListener) {
      _hasIdentifiedCacheListener = true;
      _cacheListener = listener;
    }

    _listeners.add(listener);
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    super.removeListener(listener);
    _listeners.remove(listener);

    final bool isCacheListener = listener == _cacheListener;
    if (isCacheListener) {
      _cacheListener = null;
    }

    if (_hadInitialImage && !_hasIgnoredFirstSyncRemoval && isCacheListener) {
      _hasIgnoredFirstSyncRemoval = true;
      return;
    }

    final bool onlyCacheListenerLeft = _listeners.length == 1 && _cacheListener != null;

    final bool completelyAbandoned = _listeners.isEmpty;

    if (onlyCacheListenerLeft || completelyAbandoned) {
      final onLastListenerRemoved = _onLastListenerRemoved;
      if (onLastListenerRemoved != null) {
        _onLastListenerRemoved = null;
        onLastListenerRemoved();
      }
    }
  }
}
