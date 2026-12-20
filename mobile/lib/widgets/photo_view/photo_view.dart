import 'package:flutter/material.dart';
import 'package:immich_mobile/widgets/photo_view/src/controller/photo_view_controller.dart';
import 'package:immich_mobile/widgets/photo_view/src/controller/photo_view_scalestate_controller.dart';
import 'package:immich_mobile/widgets/photo_view/src/photo_view_scale_state.dart';
import 'package:immich_mobile/widgets/photo_view/src/photo_view_wrappers.dart';
import 'package:immich_mobile/widgets/photo_view/src/utils/photo_view_hero_attributes.dart';

export 'src/controller/photo_view_controller.dart';
export 'src/controller/photo_view_scalestate_controller.dart';
export 'src/core/photo_view_gesture_detector.dart' show PhotoViewGestureDetectorScope, PhotoViewPageViewScrollPhysics;
export 'src/photo_view_computed_scale.dart';
export 'src/photo_view_scale_state.dart';
export 'src/utils/photo_view_hero_attributes.dart';

typedef PhotoViewControllerCallback = PhotoViewControllerBase Function();
typedef PhotoViewControllerCallbackBuilder = void Function(PhotoViewControllerCallback photoViewMethod);

class PhotoView extends StatefulWidget {
  const PhotoView({
    super.key,
    required this.imageProvider,
    required this.index,
    this.loadingBuilder,
    this.backgroundDecoration,
    this.wantKeepAlive = false,
    this.gaplessPlayback = false,
    this.heroAttributes,
    this.onPageBuild,
    this.controllerCallbackBuilder,
    this.scaleStateChangedCallback,
    this.enableRotation = false,
    this.semanticLabel,
    this.controller,
    this.scaleStateController,
    this.maxScale,
    this.minScale,
    this.initialScale,
    this.basePosition,
    this.scaleStateCycle,
    this.onTapUp,
    this.onTapDown,
    this.onDragStart,
    this.onDragEnd,
    this.onDragUpdate,
    this.onDragCancel,
    this.onScaleEnd,
    this.onLongPressStart,
    this.customSize,
    this.gestureDetectorBehavior,
    this.tightMode,
    this.filterQuality,
    this.disableGestures,
    this.disableScaleGestures,
    this.errorBuilder,
    this.enablePanAlways,
  }) : child = null,
       childSize = null;

  const PhotoView.customChild({
    super.key,
    required this.child,
    this.childSize,
    this.backgroundDecoration,
    this.wantKeepAlive = false,
    this.heroAttributes,
    this.onPageBuild,
    this.controllerCallbackBuilder,
    this.scaleStateChangedCallback,
    this.enableRotation = false,
    this.controller,
    this.scaleStateController,
    this.maxScale,
    this.minScale,
    this.initialScale,
    this.basePosition,
    this.scaleStateCycle,
    this.onTapUp,
    this.onTapDown,
    this.onDragStart,
    this.onDragEnd,
    this.onDragUpdate,
    this.onDragCancel,
    this.onScaleEnd,
    this.onLongPressStart,
    this.customSize,
    this.gestureDetectorBehavior,
    this.tightMode,
    this.filterQuality,
    this.disableScaleGestures,
    this.disableGestures,
    this.enablePanAlways,
  }) : semanticLabel = null,
       errorBuilder = null,
       imageProvider = null,
       gaplessPlayback = false,
       loadingBuilder = null,
       index = 0;

  final ImageProvider? imageProvider;

  final LoadingBuilder? loadingBuilder;

  final ImageErrorWidgetBuilder? errorBuilder;

  final BoxDecoration? backgroundDecoration;

  final bool wantKeepAlive;

  final String? semanticLabel;

  final bool gaplessPlayback;

  final PhotoViewHeroAttributes? heroAttributes;

  final Size? customSize;

  final ValueChanged<PhotoViewControllerBase>? onPageBuild;

  final PhotoViewControllerCallbackBuilder? controllerCallbackBuilder;

  final ValueChanged<PhotoViewScaleState>? scaleStateChangedCallback;

  final bool enableRotation;

  final Widget? child;

  final Size? childSize;

  final dynamic maxScale;

  final dynamic minScale;

  final dynamic initialScale;

  final PhotoViewControllerBase? controller;

  final PhotoViewScaleStateController? scaleStateController;

  final Alignment? basePosition;

  final ScaleStateCycle? scaleStateCycle;

  final PhotoViewImageTapUpCallback? onTapUp;

  final PhotoViewImageTapDownCallback? onTapDown;

  final PhotoViewImageDragStartCallback? onDragStart;

  final PhotoViewImageDragEndCallback? onDragEnd;

  final PhotoViewImageDragUpdateCallback? onDragUpdate;

  final VoidCallback? onDragCancel;

  final PhotoViewImageScaleEndCallback? onScaleEnd;

  final PhotoViewImageLongPressStartCallback? onLongPressStart;

  final HitTestBehavior? gestureDetectorBehavior;

  final bool? tightMode;

  final FilterQuality? filterQuality;

  final bool? disableGestures;

  final bool? disableScaleGestures;

  final bool? enablePanAlways;

  final int index;

  bool get _isCustomChild {
    return child != null;
  }

  @override
  State<StatefulWidget> createState() {
    return _PhotoViewState();
  }
}

class _PhotoViewState extends State<PhotoView> with AutomaticKeepAliveClientMixin {
  late bool _controlledController;
  late PhotoViewControllerBase _controller;
  late bool _controlledScaleStateController;
  late PhotoViewScaleStateController _scaleStateController;

  @override
  void initState() {
    super.initState();

    if (widget.controller == null) {
      _controlledController = true;
      _controller = PhotoViewController();
      widget.onPageBuild?.call(_controller);
    } else {
      _controlledController = false;
      _controller = widget.controller!;
    }

    if (widget.scaleStateController == null) {
      _controlledScaleStateController = true;
      _scaleStateController = PhotoViewScaleStateController();
    } else {
      _controlledScaleStateController = false;
      _scaleStateController = widget.scaleStateController!;
    }

    _scaleStateController.outputScaleStateStream.listen(scaleStateListener);
    widget.controllerCallbackBuilder?.call(_controllerGetter);
  }

  @override
  void didUpdateWidget(PhotoView oldWidget) {
    if (widget.controller == null) {
      if (!_controlledController) {
        _controlledController = true;
        _controller = PhotoViewController();
        widget.onPageBuild?.call(_controller);
      }
    } else {
      _controlledController = false;
      _controller = widget.controller!;
    }

    if (widget.scaleStateController == null) {
      if (!_controlledScaleStateController) {
        _controlledScaleStateController = true;
        _scaleStateController = PhotoViewScaleStateController();
      }
    } else {
      _controlledScaleStateController = false;
      _scaleStateController = widget.scaleStateController!;
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  void dispose() {
    if (_controlledController) {
      _controller.dispose();
    }
    if (_controlledScaleStateController) {
      _scaleStateController.dispose();
    }
    super.dispose();
  }

  void scaleStateListener(PhotoViewScaleState scaleState) {
    if (widget.scaleStateChangedCallback != null) {
      widget.scaleStateChangedCallback!(_scaleStateController.scaleState);
    }
  }

  PhotoViewControllerBase _controllerGetter() => _controller;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final computedOuterSize = widget.customSize ?? constraints.biggest;
        final backgroundDecoration = widget.backgroundDecoration ?? const BoxDecoration(color: Colors.transparent);

        return widget._isCustomChild
            ? CustomChildWrapper(
                childSize: widget.childSize,
                backgroundDecoration: backgroundDecoration,
                heroAttributes: widget.heroAttributes,
                scaleStateChangedCallback: widget.scaleStateChangedCallback,
                enableRotation: widget.enableRotation,
                controller: _controller,
                scaleStateController: _scaleStateController,
                maxScale: widget.maxScale,
                minScale: widget.minScale,
                initialScale: widget.initialScale,
                basePosition: widget.basePosition,
                scaleStateCycle: widget.scaleStateCycle,
                onTapUp: widget.onTapUp,
                onTapDown: widget.onTapDown,
                onDragStart: widget.onDragStart,
                onDragEnd: widget.onDragEnd,
                onDragUpdate: widget.onDragUpdate,
                onDragCancel: widget.onDragCancel,
                onScaleEnd: widget.onScaleEnd,
                onLongPressStart: widget.onLongPressStart,
                outerSize: computedOuterSize,
                gestureDetectorBehavior: widget.gestureDetectorBehavior,
                tightMode: widget.tightMode,
                filterQuality: widget.filterQuality,
                disableGestures: widget.disableGestures,
                disableScaleGestures: widget.disableScaleGestures,
                enablePanAlways: widget.enablePanAlways,
                child: widget.child,
              )
            : ImageWrapper(
                imageProvider: widget.imageProvider!,
                loadingBuilder: widget.loadingBuilder,
                backgroundDecoration: backgroundDecoration,
                semanticLabel: widget.semanticLabel,
                gaplessPlayback: widget.gaplessPlayback,
                heroAttributes: widget.heroAttributes,
                scaleStateChangedCallback: widget.scaleStateChangedCallback,
                enableRotation: widget.enableRotation,
                controller: _controller,
                scaleStateController: _scaleStateController,
                maxScale: widget.maxScale,
                minScale: widget.minScale,
                initialScale: widget.initialScale,
                basePosition: widget.basePosition,
                scaleStateCycle: widget.scaleStateCycle,
                onTapUp: widget.onTapUp,
                onTapDown: widget.onTapDown,
                onDragStart: widget.onDragStart,
                onDragEnd: widget.onDragEnd,
                onDragUpdate: widget.onDragUpdate,
                onDragCancel: widget.onDragCancel,
                onScaleEnd: widget.onScaleEnd,
                onLongPressStart: widget.onLongPressStart,
                outerSize: computedOuterSize,
                gestureDetectorBehavior: widget.gestureDetectorBehavior,
                tightMode: widget.tightMode,
                filterQuality: widget.filterQuality,
                disableGestures: widget.disableGestures,
                disableScaleGestures: widget.disableScaleGestures,
                errorBuilder: widget.errorBuilder,
                enablePanAlways: widget.enablePanAlways,
                index: widget.index,
              );
      },
    );
  }

  @override
  bool get wantKeepAlive => widget.wantKeepAlive;
}

PhotoViewScaleState defaultScaleStateCycle(PhotoViewScaleState actual) => switch (actual) {
  PhotoViewScaleState.initial => PhotoViewScaleState.covering,
  PhotoViewScaleState.covering => PhotoViewScaleState.originalSize,
  PhotoViewScaleState.originalSize => PhotoViewScaleState.initial,
  PhotoViewScaleState.zoomedIn || PhotoViewScaleState.zoomedOut => PhotoViewScaleState.initial,
};

typedef ScaleStateCycle = PhotoViewScaleState Function(PhotoViewScaleState actual);

typedef PhotoViewImageTapUpCallback =
    Function(BuildContext context, TapUpDetails details, PhotoViewControllerValue controllerValue);

typedef PhotoViewImageTapDownCallback =
    Function(BuildContext context, TapDownDetails details, PhotoViewControllerValue controllerValue);

typedef PhotoViewImageDragStartCallback =
    Function(
      BuildContext context,
      DragStartDetails details,
      PhotoViewControllerBase controllerValue,
      PhotoViewScaleStateController scaleStateController,
    );

typedef PhotoViewImageDragUpdateCallback =
    Function(BuildContext context, DragUpdateDetails details, PhotoViewControllerValue controllerValue);

typedef PhotoViewImageDragEndCallback =
    Function(BuildContext context, DragEndDetails details, PhotoViewControllerValue controllerValue);

typedef PhotoViewImageScaleEndCallback =
    Function(BuildContext context, ScaleEndDetails details, PhotoViewControllerValue controllerValue);

typedef PhotoViewImageLongPressStartCallback =
    Function(BuildContext context, LongPressStartDetails details, PhotoViewControllerValue controllerValue);

typedef LoadingBuilder = Widget Function(BuildContext context, ImageChunkEvent? event, int index);
