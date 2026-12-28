// Zoom shared by the streamed and downloaded readers (BUG-062).
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Pinch zoom worked out from the raw touches. Left to the gesture arena, a
/// page swipe or list scroll that has already claimed the first finger swallows
/// the pinch, so the viewer pauses both while [pinching] and this applies the
/// zoom itself.
///
/// The widget using it wraps its content in [zoomArea] and gives its
/// InteractiveViewers [zoomController] with scaling switched off, leaving them
/// the one-finger pan.
mixin ReaderZoom<T extends StatefulWidget> on State<T> {
  static const maxZoom = 5.0;

  late final zoomController = TransformationController()..addListener(_zoomMoved);

  // Where each finger on the screen is, in the order they landed.
  final _touches = <int, Offset>{};
  final _areaKey = GlobalKey();
  bool _zoomed = false;

  // Taken when two fingers are down: how far apart they were, the zoom then,
  // and the point of the page that was between them.
  double _startSpread = 0;
  double _startScale = 1;
  Offset _held = Offset.zero;

  bool get zoomed => _zoomed;
  bool get pinching => _touches.length >= 2;

  /// [zoomed] has changed.
  void onZoomedChanged(bool zoomed) {}

  /// The view has moved and no finger is on the screen.
  void onZoomSettled() {}

  /// How big what is being zoomed is when not zoomed: the area it is shown in,
  /// unless a page may be bigger than that (a fit that overflows the screen).
  Size zoomContentSize(Size area) => area;

  void resetZoom() => zoomController.value = Matrix4.identity();

  void _zoomMoved() {
    final zoomed = zoomController.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) {
      setState(() => _zoomed = zoomed);
      onZoomedChanged(zoomed);
    }
    if (_touches.isEmpty) onZoomSettled();
  }

  (Offset, Offset) get _pair {
    final points = _touches.values.take(2).toList();
    return (points[0], points[1]);
  }

  void _holdPinch() {
    final (a, b) = _pair;
    _startSpread = (a - b).distance;
    _startScale = zoomController.value.getMaxScaleOnAxis();
    _held = zoomController.toScene((a + b) / 2);
  }

  void _applyPinch() {
    final size = (_areaKey.currentContext!.findRenderObject()! as RenderBox).size;
    final (a, b) = _pair;
    if (_startSpread < 1) return;
    final scale = (_startScale * (a - b).distance / _startSpread).clamp(1.0, maxZoom);
    // Keep the held point under the fingers, without leaving a gap at any edge.
    final wanted = (a + b) / 2 - _held * scale;
    final content = zoomContentSize(size);
    zoomController.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(
        wanted.dx.clamp(math.min(0.0, size.width - content.width * scale), 0.0),
        wanted.dy.clamp(math.min(0.0, size.height - content.height * scale), 0.0),
        0,
      );
  }

  void _down(PointerDownEvent event) {
    final wasPinching = pinching;
    _touches[event.pointer] = event.localPosition;
    if (pinching && !wasPinching) {
      _holdPinch();
      // Rebuild so the swipe or scroll is paused; that also drops a swipe the
      // first finger had started, leaving the page square.
      setState(() {});
    }
  }

  void _move(PointerMoveEvent event) {
    if (!_touches.containsKey(event.pointer)) return;
    _touches[event.pointer] = event.localPosition;
    if (pinching) _applyPinch();
  }

  void _up(PointerEvent event) {
    final wasPinching = pinching;
    if (_touches.remove(event.pointer) == null) return;
    if (pinching) {
      // A spare finger is still down: carry on from the two that remain.
      _holdPinch();
    } else if (wasPinching) {
      setState(() {});
    }
    if (_touches.isEmpty) onZoomSettled();
  }

  Widget zoomArea({required Widget child}) => Listener(
        key: _areaKey,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: child,
      );

  @override
  void dispose() {
    zoomController.dispose();
    super.dispose();
  }
}
