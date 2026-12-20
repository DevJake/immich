import 'dart:async';

import 'package:flutter/widgets.dart';

abstract interface class SlideshowDelegate {
  int? nextIndexAfter(int index);

  Duration? videoProgressOf(int index);

  bool isVideoCompleted(int index);

  void onPlaybackChanged(int index, bool playing);

  void onShowSlide(int index, int prevIndex);
}

class SlideshowController extends ChangeNotifier {
  final SlideshowDelegate delegate;

  late final AnimationController _animationController;

  int _currentIndex;

  int? _nextIndex;

  bool _paused = false;
  bool _shouldZoomOut = true;

  Duration _lastVideoPosition = Duration.zero;

  SlideshowController({
    required TickerProvider vsync,
    required Duration slideDuration,
    required int initialIndex,
    required this.delegate,
  }) : _currentIndex = initialIndex {
    _animationController =
        AnimationController(vsync: vsync, duration: slideDuration, animationBehavior: AnimationBehavior.preserve)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) {
              _onAnimationElapsed();
            }
          });

    _nextIndex = initialIndex;
  }

  int get currentIndex => _currentIndex;

  // ignore: unused-code
  int? get nextIndex => _nextIndex;

  bool get paused => _paused;

  bool get shouldZoomOut => _shouldZoomOut;

  Animation<double> get progress => _animationController;

  set slideDuration(Duration duration) {
    _animationController.duration = duration;

    if (!_paused && _animationController.isAnimating) {
      unawaited(_animationController.forward());
    }
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void pause() {
    _paused = true;
    _animationController.stop();

    delegate.onPlaybackChanged(_currentIndex, false);

    notifyListeners();
  }

  void resume() {
    _paused = false;
    notifyListeners();

    if (delegate.isVideoCompleted(_currentIndex)) {
      goToNextSlide();
      return;
    }

    if (_animationController.isCompleted) {
      _animationController.value = 0.0;
    }

    unawaited(_animationController.forward());

    delegate.onPlaybackChanged(_currentIndex, true);
  }

  void goToNextSlide() {
    _animationController.stop();

    final targetIndex = _nextIndex;

    if (targetIndex == null) {
      _paused = true;

      notifyListeners();
      return;
    }

    delegate.onShowSlide(targetIndex, _currentIndex);
  }

  void didCompleteShowSlide(int index) {
    _currentIndex = index;
    _nextIndex = delegate.nextIndexAfter(index);

    _shouldZoomOut = !_shouldZoomOut;

    if (delegate.videoProgressOf(index) != null) {
      _paused = false;
    }

    _startSlideTimer();

    notifyListeners();
  }

  void didCompleteVideo() {
    if (!_paused) {
      goToNextSlide();
    }
  }

  void recalculateNextIndex() {
    _nextIndex = delegate.nextIndexAfter(_currentIndex);

    notifyListeners();
  }

  void _startSlideTimer() {
    _lastVideoPosition = delegate.videoProgressOf(_currentIndex) ?? Duration.zero;

    if (_paused) {
      _animationController.value = 0.0;
    } else {
      unawaited(_animationController.forward(from: 0.0));
    }
  }

  void _onAnimationElapsed() {
    final videoPosition = delegate.videoProgressOf(_currentIndex);

    if (videoPosition != null && videoPosition != _lastVideoPosition) {
      _lastVideoPosition = videoPosition;

      unawaited(_animationController.forward(from: 0.0));

      return;
    }

    goToNextSlide();
  }
}
