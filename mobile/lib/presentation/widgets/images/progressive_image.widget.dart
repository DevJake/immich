import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class ProgressiveImage extends StatefulWidget {
  const ProgressiveImage({required this.provider, required this.builder, super.key});

  final ImageProvider provider;

  final Widget Function(BuildContext context, ImageProvider provider) builder;

  @override
  State<ProgressiveImage> createState() => _ProgressiveImageState();
}

class _ProgressiveImageState extends State<ProgressiveImage> {
  ImageInfo? _info;

  ImageStream? _activeStream;
  ImageStreamListener? _listener;

  _SingleFrameImageProvider? _frame;

  bool _isFirstFrame = true;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(ProgressiveImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.provider != oldWidget.provider) {
      _resolve();
    }
  }

  @override
  void dispose() {
    _removeListener();
    _setImageInfo(null);

    super.dispose();
  }

  void _resolve() {
    final stream = widget.provider.resolve(ImageConfiguration.empty);
    if (_activeStream?.key == stream.key) {
      return;
    }

    _removeListener();
    _isFirstFrame = true;
    _frame = null;

    _listener = ImageStreamListener(_onFrame, onError: (error, stackTrace) => {});
    _activeStream = stream;

    _activeStream?.addListener(_listener!);
  }

  void _removeListener() {
    if (_listener == null) {
      return;
    }

    _activeStream?.removeListener(_listener!);
    _listener = null;
  }

  void _onFrame(ImageInfo info, bool synchronousCall) {
    if (_isFirstFrame) {
      _isFirstFrame = false;
      info.dispose();

      return;
    }

    if (_activeStream?.completer is MultiFrameImageStreamCompleter) {
      info.dispose();

      return;
    }

    void setFrame() {
      _setImageInfo(info);

      _frame = _SingleFrameImageProvider(info);
    }

    if (synchronousCall) {
      setFrame();
    } else {
      setState(setFrame);
    }
  }

  void _setImageInfo(ImageInfo? info) {
    final oldInfo = _info;
    _info = info;

    if (oldInfo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => oldInfo.dispose());
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _frame ?? widget.provider);
}

class _SingleFrameImageProvider extends ImageProvider<_SingleFrameImageProvider> {
  const _SingleFrameImageProvider(this.info);

  final ImageInfo info;

  @override
  Future<_SingleFrameImageProvider> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_SingleFrameImageProvider key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(SynchronousFuture(info.clone()));

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _SingleFrameImageProvider key,
    ImageErrorListener handleError,
  ) {
    stream.setCompleter(loadImage(key, PaintingBinding.instance.instantiateImageCodecWithSize));
  }
}
