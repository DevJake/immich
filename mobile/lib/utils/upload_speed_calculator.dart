class UploadSpeedCalculator {
  UploadSpeedCalculator({this.windowSize = 5});

  final int windowSize;

  final List<double> _speedSamples = [];

  DateTime? _lastUpdateTime;

  int _lastBytes = 0;

  int _totalBytes = 0;

  double update(int currentBytes, int totalBytes) {
    final now = DateTime.now();
    _totalBytes = totalBytes;

    if (_lastUpdateTime == null) {
      _lastUpdateTime = now;
      _lastBytes = currentBytes;
      return -1;
    }

    final elapsed = now.difference(_lastUpdateTime!);

    if (elapsed.inMilliseconds < 100) {
      return _currentSpeed;
    }

    final bytesTransferred = currentBytes - _lastBytes;
    final elapsedSeconds = elapsed.inMilliseconds / 1000.0;

    final bytesPerSecond = bytesTransferred / elapsedSeconds;
    final mbPerSecond = bytesPerSecond / (1024 * 1024);

    _speedSamples.add(mbPerSecond);
    if (_speedSamples.length > windowSize) {
      _speedSamples.removeAt(0);
    }

    _lastUpdateTime = now;
    _lastBytes = currentBytes;

    return _currentSpeed;
  }

  double get _currentSpeed {
    if (_speedSamples.isEmpty) {
      return -1;
    }
    final sum = _speedSamples.fold(0.0, (prev, speed) => prev + speed);
    return sum / _speedSamples.length;
  }

  // ignore: unused-code
  double get speed => _currentSpeed;

  String get speedAsString {
    final s = _currentSpeed;
    return switch (s) {
      <= 0 => '-- MB/s',
      >= 1 => '${s.round()} MB/s',
      _ => '${(s * 1000).round()} kB/s',
    };
  }

  Duration get timeRemaining {
    final s = _currentSpeed;
    if (s <= 0 || _totalBytes <= 0 || _lastBytes >= _totalBytes) {
      return const Duration(seconds: -1);
    }

    final remainingBytes = _totalBytes - _lastBytes;
    final bytesPerSecond = s * 1024 * 1024;
    final secondsRemaining = remainingBytes / bytesPerSecond;

    return Duration(seconds: secondsRemaining.round());
  }

  // ignore: unused-code
  String get timeRemainingAsString {
    final remaining = timeRemaining;
    return switch (remaining.inSeconds) {
      <= 0 => '--:--',
      < 3600 =>
        '${remaining.inMinutes.toString().padLeft(2, "0")}'
            ':${remaining.inSeconds.remainder(60).toString().padLeft(2, "0")}',
      _ =>
        '${remaining.inHours}'
            ':${remaining.inMinutes.remainder(60).toString().padLeft(2, "0")}'
            ':${remaining.inSeconds.remainder(60).toString().padLeft(2, "0")}',
    };
  }
}

class UploadSpeedManager {
  final Map<String, UploadSpeedCalculator> _calculators = {};

  UploadSpeedCalculator getCalculator(String taskId) {
    return _calculators.putIfAbsent(taskId, () => UploadSpeedCalculator());
  }

  String updateProgress(String taskId, int currentBytes, int totalBytes) {
    final calculator = getCalculator(taskId);
    calculator.update(currentBytes, totalBytes);
    return calculator.speedAsString;
  }

  void removeTask(String taskId) {
    _calculators.remove(taskId);
  }

  void clear() {
    _calculators.clear();
  }
}
