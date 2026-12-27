import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/theme.dart';
import 'image_widgets.dart';

/// Full-page zoomable image viewport shared by the directory image viewer and
/// the single image viewer.
///
/// The [InteractiveViewer] child fills the whole viewport, so pinch/pan
/// gestures are recognized on the black bars too and a zoomed image can cover
/// the full screen. The viewport reports zoom and multi-touch state so a
/// surrounding [PageView] can disable paging while the user is zooming or
/// panning, and supports double-tap zoom around the tap point.
class ZoomableImageViewport extends StatefulWidget {
  const ZoomableImageViewport({
    super.key,
    required this.url,
    this.viewerKey,
    this.minScale = 1.0,
    this.maxScale = 5.0,
    this.doubleTapScale = 2.5,
    this.decodeScale = 2.0,
    this.decodeCap = 2160,
    this.resetToken = 0,
    this.onZoomChanged,
    this.onMultiTouchChanged,
  });

  final String url;

  /// Key attached to the inner [InteractiveViewer].
  final Key? viewerKey;
  final double minScale;
  final double maxScale;
  final double doubleTapScale;
  final double decodeScale;
  final int decodeCap;

  /// Changing this value resets the current zoom matrix to identity.
  final int resetToken;

  /// Called when the zoomed state crosses between 1x and above 1x.
  final ValueChanged<bool>? onZoomChanged;

  /// Called when a second pointer touches the viewport and when it leaves.
  final ValueChanged<bool>? onMultiTouchChanged;

  @override
  State<ZoomableImageViewport> createState() => _ZoomableImageViewportState();
}

class _ZoomableImageViewportState extends State<ZoomableImageViewport>
    with SingleTickerProviderStateMixin {
  final _controller = TransformationController();
  late final AnimationController _animation;
  Animation<Matrix4>? _zoomAnimation;
  final Set<int> _pointers = <int>{};
  Offset _doubleTapPosition = Offset.zero;
  bool _zoomed = false;
  bool _multiTouch = false;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _animation.addListener(() {
      final animation = _zoomAnimation;
      if (animation != null) _controller.value = animation.value;
    });
    _controller.addListener(_onTransformChanged);
  }

  @override
  void didUpdateWidget(covariant ZoomableImageViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetToken != widget.resetToken) {
      _resetZoom();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTransformChanged);
    _controller.dispose();
    _animation.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final zoomed =
        _controller.value.getMaxScaleOnAxis() > widget.minScale + 0.001;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    _notifyZoom(zoomed);
  }

  void _notifyZoom(bool zoomed) {
    final callback = widget.onZoomChanged;
    if (callback == null) return;
    // Reset callbacks can fire from didUpdateWidget during the build phase;
    // defer those to the next frame so the parent does not call setState
    // while building.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) callback(zoomed);
      });
      return;
    }
    callback(zoomed);
  }

  void _resetZoom() {
    _animation.stop();
    _zoomAnimation = null;
    if (_zoomed || _controller.value != Matrix4.identity()) {
      _controller.value = Matrix4.identity();
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    _setMultiTouch(_pointers.length >= 2);
  }

  void _handlePointerEnd(PointerEvent event) {
    _pointers.remove(event.pointer);
    _setMultiTouch(_pointers.length >= 2);
  }

  void _setMultiTouch(bool value) {
    if (value == _multiTouch) return;
    _multiTouch = value;
    widget.onMultiTouchChanged?.call(value);
  }

  void _handleDoubleTap() {
    _animation.stop();
    final current = _controller.value.clone();
    final currentScale = current.getMaxScaleOnAxis();
    final Matrix4 target;
    if (currentScale > widget.minScale + 0.001) {
      target = Matrix4.identity();
    } else {
      final scale = widget.doubleTapScale
          .clamp(widget.minScale, widget.maxScale)
          .toDouble();
      final focal = _doubleTapPosition;
      target = Matrix4.identity()
        ..translateByDouble(
          focal.dx * (1 - scale),
          focal.dy * (1 - scale),
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1);
    }
    _zoomAnimation = Matrix4Tween(
      begin: current,
      end: target,
    ).animate(CurvedAnimation(parent: _animation, curve: Curves.easeOut));
    _animation
      ..reset()
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _handlePointerDown,
      onPointerUp: _handlePointerEnd,
      onPointerCancel: _handlePointerEnd,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTapDown: (details) =>
            _doubleTapPosition = details.localPosition,
        onDoubleTap: _handleDoubleTap,
        child: InteractiveViewer(
          key: widget.viewerKey,
          transformationController: _controller,
          minScale: widget.minScale,
          maxScale: widget.maxScale,
          boundaryMargin: EdgeInsets.zero,
          clipBehavior: Clip.hardEdge,
          onInteractionStart: (_) {
            if (_animation.isAnimating) _animation.stop();
          },
          child: SizedBox.expand(
            child: AuthenticatedImage(
              url: widget.url,
              fit: BoxFit.contain,
              decodeScale: widget.decodeScale,
              decodeCap: widget.decodeCap,
              backgroundColor: StashTokens.of(context).playerBackground,
            ),
          ),
        ),
      ),
    );
  }
}
