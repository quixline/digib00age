// A comic page drawn at the size its fit gives it, and what the two readers
// share for laying pages out by fit (v2.13 Item 7).
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/tokens.dart';
import 'reader_fit.dart';
import 'reader_zoom.dart';

/// One page, as large as [fit] makes it in [view]. It shows [placeholder] until
/// its first frame, then the picture with no fade, and tells [onSize] the
/// picture's own size once it is known; until then it is drawn as [guess].
/// When [image] changes (screen size to full size and back) the old copy stays
/// up until the new one is ready.
class FittedPage extends StatefulWidget {
  final ImageProvider image;
  final ReaderFit fit;
  final Size view;
  final Size guess;
  final Widget placeholder;
  final Widget error;
  final ValueChanged<Size>? onSize;

  const FittedPage({
    super.key,
    required this.image,
    required this.fit,
    required this.view,
    required this.guess,
    required this.placeholder,
    required this.error,
    this.onSize,
  });

  @override
  State<FittedPage> createState() => _FittedPageState();
}

class _FittedPageState extends State<FittedPage> {
  ImageStream? _stream;
  late final ImageStreamListener _listener =
      ImageStreamListener(_gotImage, onError: (_, _) {});
  Size? _natural;
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(FittedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _resolve();
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  // The same stream the Image below listens to, so the picture is loaded once.
  void _resolve() {
    final next = widget.image.resolve(createLocalImageConfiguration(context));
    if (next.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = next..addListener(_listener);
  }

  void _gotImage(ImageInfo info, bool synchronous) {
    final natural = Size(info.image.width.toDouble(), info.image.height.toDouble());
    if (natural == _natural) return;
    _natural = natural;
    if (mounted) setState(() {});
    // The reader is told after this frame: it may be building now.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSize?.call(natural);
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = drawnSize(widget.fit, widget.view, _natural ?? widget.guess,
        MediaQuery.devicePixelRatioOf(context));
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Image(
        image: widget.image,
        width: size.width,
        height: size.height,
        // The size already has the picture's shape.
        fit: BoxFit.fill,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, _) {
          if (frame != null) _shown = true;
          return _shown ? child : widget.placeholder;
        },
        errorBuilder: (_, _, _) => widget.error,
      ),
    );
  }
}

/// What the streamed and downloaded page views share for fitting pages: the size
/// each page turned out to be, and what to do when a page is bigger than the
/// screen.
mixin PageFitting<T extends StatefulWidget> on ReaderZoom<T> {
  /// The fit in use.
  ReaderFit get currentFit;

  /// The page on screen in page mode.
  int get visiblePageIndex;

  /// The sideways scroll of scroll mode's column, when a page is wider than the screen.
  final sideways = ScrollController(keepScrollOffset: false);

  /// Each page's own size, once seen.
  final naturals = <int, Size>{};

  /// The window a page sits in, as last laid out in page mode.
  Size? pageWindow;

  Size get guessPage => typicalPage(naturals.values);

  void pageSized(int index, Size natural) {
    if (naturals[index] == natural) return;
    setState(() => naturals[index] = natural);
  }

  Size _drawn(Size natural, Size view) =>
      drawnSize(currentFit, view, natural, MediaQuery.devicePixelRatioOf(context));

  /// How wide scroll mode's column has to be: the window, or the widest page seen.
  double columnWidth(Size view) => naturals.values
      .fold<double>(view.width, (widest, n) => math.max(widest, _drawn(n, view).width));

  /// Whether the page on screen in page mode is bigger than the window, so that
  /// a drag moves it about rather than turning the page.
  bool get pageOverflows {
    final view = pageWindow;
    final natural = naturals[visiblePageIndex];
    if (view == null || natural == null) return false;
    return overflows(view, _drawn(natural, view));
  }

  static const _loading = Center(child: CircularProgressIndicator(strokeWidth: 2));
  Widget _broken(double size) =>
      Center(child: Icon(Icons.broken_image, color: AppColors.dark.textMuted, size: size));

  /// Scroll mode: [list] in a column as wide as the widest page, which scrolls
  /// sideways when that is wider than the window.
  Widget scrollColumn(BoxConstraints window, Widget list) {
    final view = Size(window.maxWidth, window.maxHeight);
    final width = columnWidth(view);
    final wide = width > view.width + overflowSlack;
    return SingleChildScrollView(
      controller: sideways,
      scrollDirection: Axis.horizontal,
      // Zoomed, the viewer moves the page about instead.
      physics: wide && !zoomed && !pinching ? null : const NeverScrollableScrollPhysics(),
      child: SizedBox(width: width, height: view.height, child: list),
    );
  }

  /// One page of scroll mode's column, centred in it.
  Widget scrollPage(BoxConstraints window, int index, ImageProvider image, {Key? key}) {
    final view = Size(window.maxWidth, window.maxHeight);
    return Center(
      child: FittedPage(
        key: key,
        image: image,
        fit: currentFit,
        view: view,
        guess: guessPage,
        placeholder: _loading,
        error: _broken(48),
        onSize: (size) => pageSized(index, size),
      ),
    );
  }

  /// Page mode: the page at its fit, centred along an axis it fits in and
  /// starting at the top left of one it doesn't, which the viewer then pans.
  Widget fittedPage(BoxConstraints window, int index, ImageProvider image, {Key? key}) {
    final view = Size(window.maxWidth, window.maxHeight);
    pageWindow = view;
    final drawn = _drawn(naturals[index] ?? guessPage, view);
    return InteractiveViewer(
      transformationController: zoomController,
      maxScale: ReaderZoom.maxZoom,
      scaleEnabled: false,
      panEnabled: !pinching,
      constrained: false,
      child: SizedBox(
        width: math.max(view.width, drawn.width),
        height: math.max(view.height, drawn.height),
        child: Center(
          child: FittedPage(
            key: key,
            image: image,
            fit: currentFit,
            view: view,
            guess: guessPage,
            placeholder: _loading,
            error: _broken(64),
            onSize: (size) => pageSized(index, size),
          ),
        ),
      ),
    );
  }

  /// The page on screen in page mode, with what is not visible of it.
  @override
  Size zoomContentSize(Size area) {
    final view = pageWindow;
    final natural = naturals[visiblePageIndex];
    if (view == null || natural == null) return area;
    final drawn = _drawn(natural, view);
    return Size(math.max(area.width, drawn.width), math.max(area.height, drawn.height));
  }

  @override
  void dispose() {
    sideways.dispose();
    super.dispose();
  }
}
