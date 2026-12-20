import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart'
    show
        LoadingBuilder,
        PhotoView,
        PhotoViewControllerCallback,
        PhotoViewImageDragEndCallback,
        PhotoViewImageDragStartCallback,
        PhotoViewImageDragUpdateCallback,
        PhotoViewImageLongPressStartCallback,
        PhotoViewImageScaleEndCallback,
        PhotoViewImageTapDownCallback,
        PhotoViewImageTapUpCallback,
        ScaleStateCycle;
import 'package:immich_mobile/widgets/photo_view/src/controller/photo_view_controller.dart';
import 'package:immich_mobile/widgets/photo_view/src/controller/photo_view_scalestate_controller.dart';
import 'package:immich_mobile/widgets/photo_view/src/core/photo_view_gesture_detector.dart';
import 'package:immich_mobile/widgets/photo_view/src/photo_view_scale_state.dart';
import 'package:immich_mobile/widgets/photo_view/src/utils/photo_view_hero_attributes.dart';

typedef PhotoViewGalleryPageChangedCallback = void Function(int index, PhotoViewControllerBase? controller);

typedef PhotoViewGalleryBuilder = PhotoViewGalleryPageOptions Function(BuildContext context, int index);

class PhotoViewGallery extends StatefulWidget {
  const PhotoViewGallery({
    super.key,
    required this.pageOptions,
    this.loadingBuilder,
    this.backgroundDecoration,
    this.wantKeepAlive = false,
    this.gaplessPlayback = false,
    this.reverse = false,
    this.pageController,
    this.onPageChanged,
    this.onPageBuild,
    this.scaleStateChangedCallback,
    this.enableRotation = false,
    this.scrollPhysics,
    this.scrollDirection = Axis.horizontal,
    this.customSize,
    this.allowImplicitScrolling = false,
    this.enablePanAlways = false,
  }) : itemCount = null,
       builder = null;

  const PhotoViewGallery.builder({
    super.key,
    required int this.itemCount,
    required PhotoViewGalleryBuilder this.builder,
    this.loadingBuilder,
    this.backgroundDecoration,
    this.wantKeepAlive = false,
    this.gaplessPlayback = false,
    this.reverse = false,
    this.pageController,
    this.onPageChanged,
    this.onPageBuild,
    this.scaleStateChangedCallback,
    this.enableRotation = false,
    this.scrollPhysics,
    this.scrollDirection = Axis.horizontal,
    this.customSize,
    this.allowImplicitScrolling = false,
    this.enablePanAlways = false,
  }) : pageOptions = null;

  final List<PhotoViewGalleryPageOptions>? pageOptions;

  final int? itemCount;

  final PhotoViewGalleryBuilder? builder;

  final ScrollPhysics? scrollPhysics;

  final LoadingBuilder? loadingBuilder;

  final BoxDecoration? backgroundDecoration;

  final bool wantKeepAlive;

  final bool enablePanAlways;

  final bool gaplessPlayback;

  final bool reverse;

  final PageController? pageController;

  final PhotoViewGalleryPageChangedCallback? onPageChanged;

  final ValueChanged<PhotoViewControllerBase>? onPageBuild;

  final ValueChanged<PhotoViewScaleState>? scaleStateChangedCallback;

  final bool enableRotation;

  final Size? customSize;

  final Axis scrollDirection;

  final bool allowImplicitScrolling;

  bool get _isBuilder => builder != null;

  @override
  State<StatefulWidget> createState() {
    return _PhotoViewGalleryState();
  }
}

class _PhotoViewGalleryState extends State<PhotoViewGallery> {
  late final PageController _controller = widget.pageController ?? PageController();
  PhotoViewControllerCallback? _getController;

  void scaleStateChangedCallback(PhotoViewScaleState scaleState) {
    if (widget.scaleStateChangedCallback != null) {
      widget.scaleStateChangedCallback!(scaleState);
    }
  }

  int get actualPage {
    return _controller.hasClients ? _controller.page!.floor() : 0;
  }

  int get itemCount {
    if (widget._isBuilder) {
      return widget.itemCount!;
    }
    return widget.pageOptions!.length;
  }

  void _getControllerCallbackBuilder(PhotoViewControllerCallback method) {
    _getController = method;
  }

  void _onPageChange(int page) {
    widget.onPageChanged?.call(page, _getController?.call());
  }

  @override
  Widget build(BuildContext context) {
    return PhotoViewGestureDetectorScope(
      axis: widget.scrollDirection,
      child: PageView.builder(
        reverse: widget.reverse,
        controller: _controller,
        onPageChanged: _onPageChange,
        itemCount: itemCount,
        itemBuilder: _buildItem,
        scrollDirection: widget.scrollDirection,
        physics: widget.scrollPhysics,
        allowImplicitScrolling: widget.allowImplicitScrolling,
      ),
    );
  }

  Widget _buildItem(BuildContext context, int index) {
    final pageOption = _buildPageOption(context, index);
    final isCustomChild = pageOption.child != null;

    final PhotoView photoView = isCustomChild
        ? PhotoView.customChild(
            key: pageOption.key ?? ObjectKey(index),
            childSize: pageOption.childSize,
            backgroundDecoration: widget.backgroundDecoration,
            wantKeepAlive: false,
            controller: pageOption.controller,
            scaleStateController: pageOption.scaleStateController,
            customSize: widget.customSize,
            onPageBuild: widget.onPageBuild,
            controllerCallbackBuilder: _getControllerCallbackBuilder,
            scaleStateChangedCallback: scaleStateChangedCallback,
            enableRotation: widget.enableRotation,
            initialScale: pageOption.initialScale,
            minScale: pageOption.minScale,
            maxScale: pageOption.maxScale,
            scaleStateCycle: pageOption.scaleStateCycle,
            onTapUp: pageOption.onTapUp,
            onTapDown: pageOption.onTapDown,
            onDragStart: pageOption.onDragStart,
            onDragEnd: pageOption.onDragEnd,
            onDragUpdate: pageOption.onDragUpdate,
            onDragCancel: pageOption.onDragCancel,
            onScaleEnd: pageOption.onScaleEnd,
            onLongPressStart: pageOption.onLongPressStart,
            gestureDetectorBehavior: pageOption.gestureDetectorBehavior,
            tightMode: pageOption.tightMode,
            filterQuality: pageOption.filterQuality,
            basePosition: pageOption.basePosition,
            disableGestures: pageOption.disableGestures,
            disableScaleGestures: pageOption.disableScaleGestures,
            heroAttributes: pageOption.heroAttributes,
            enablePanAlways: widget.enablePanAlways,
            child: pageOption.child,
          )
        : PhotoView(
            key: pageOption.key ?? ObjectKey(index),
            index: index,
            imageProvider: pageOption.imageProvider,
            loadingBuilder: widget.loadingBuilder,
            backgroundDecoration: widget.backgroundDecoration,
            semanticLabel: pageOption.semanticLabel,
            wantKeepAlive: false,
            controller: pageOption.controller,
            onPageBuild: widget.onPageBuild,
            controllerCallbackBuilder: _getControllerCallbackBuilder,
            scaleStateController: pageOption.scaleStateController,
            customSize: widget.customSize,
            gaplessPlayback: widget.gaplessPlayback,
            scaleStateChangedCallback: scaleStateChangedCallback,
            enableRotation: widget.enableRotation,
            initialScale: pageOption.initialScale,
            minScale: pageOption.minScale,
            maxScale: pageOption.maxScale,
            scaleStateCycle: pageOption.scaleStateCycle,
            onTapUp: pageOption.onTapUp,
            onTapDown: pageOption.onTapDown,
            onDragStart: pageOption.onDragStart,
            onDragEnd: pageOption.onDragEnd,
            onDragUpdate: pageOption.onDragUpdate,
            onDragCancel: pageOption.onDragCancel,
            onScaleEnd: pageOption.onScaleEnd,
            onLongPressStart: pageOption.onLongPressStart,
            gestureDetectorBehavior: pageOption.gestureDetectorBehavior,
            tightMode: pageOption.tightMode,
            filterQuality: pageOption.filterQuality,
            basePosition: pageOption.basePosition,
            disableGestures: pageOption.disableGestures,
            disableScaleGestures: pageOption.disableScaleGestures,
            enablePanAlways: widget.enablePanAlways,
            errorBuilder: pageOption.errorBuilder,
            heroAttributes: pageOption.heroAttributes,
          );

    return ClipRect(child: photoView);
  }

  PhotoViewGalleryPageOptions _buildPageOption(BuildContext context, int index) {
    if (widget._isBuilder) {
      return widget.builder!(context, index);
    }
    return widget.pageOptions![index];
  }
}

class PhotoViewGalleryPageOptions {
  const PhotoViewGalleryPageOptions({
    this.key,
    required ImageProvider this.imageProvider,
    this.heroAttributes,
    this.semanticLabel,
    this.minScale,
    this.maxScale,
    this.initialScale,
    this.controller,
    this.scaleStateController,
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
    this.gestureDetectorBehavior,
    this.tightMode,
    this.filterQuality,
    this.disableScaleGestures,
    this.disableGestures,
    this.errorBuilder,
  }) : child = null,
       childSize = null;

  const PhotoViewGalleryPageOptions.customChild({
    this.key,
    required this.child,
    this.childSize,
    this.semanticLabel,
    this.heroAttributes,
    this.minScale,
    this.maxScale,
    this.initialScale,
    this.controller,
    this.scaleStateController,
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
    this.gestureDetectorBehavior,
    this.tightMode,
    this.filterQuality,
    this.disableScaleGestures,
    this.disableGestures,
  }) : errorBuilder = null,
       imageProvider = null;

  final Key? key;

  final ImageProvider? imageProvider;

  final PhotoViewHeroAttributes? heroAttributes;

  final String? semanticLabel;

  final dynamic minScale;

  final dynamic maxScale;

  final dynamic initialScale;

  final PhotoViewController? controller;

  final PhotoViewScaleStateController? scaleStateController;

  final Alignment? basePosition;

  final Widget? child;

  final Size? childSize;

  final ScaleStateCycle? scaleStateCycle;

  final PhotoViewImageTapUpCallback? onTapUp;

  final PhotoViewImageDragStartCallback? onDragStart;

  final PhotoViewImageDragEndCallback? onDragEnd;

  final PhotoViewImageDragUpdateCallback? onDragUpdate;

  final VoidCallback? onDragCancel;

  final PhotoViewImageTapDownCallback? onTapDown;

  final PhotoViewImageScaleEndCallback? onScaleEnd;

  final PhotoViewImageLongPressStartCallback? onLongPressStart;

  final HitTestBehavior? gestureDetectorBehavior;

  final bool? tightMode;

  final bool? disableGestures;

  final bool? disableScaleGestures;

  final FilterQuality? filterQuality;

  final ImageErrorWidgetBuilder? errorBuilder;
}
