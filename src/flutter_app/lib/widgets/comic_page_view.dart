import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/local_cbz_service.dart';
import 'comic_page_image.dart';

enum ReadingMode { scroll, page }

// ─────────────────────────────────────────────────────────────────────────────
// Server-mode reader (URL-based pages)
// ─────────────────────────────────────────────────────────────────────────────

class ComicPageView extends StatefulWidget {
  final List<String> pageUrls;
  final ReadingMode mode;
  final bool reversePages;
  final int initialPage;
  final ValueChanged<int> onPageChanged;
  // Fired when the reader tries to go past the last page — a forward swipe
  // past the end (page mode) or a scroll attempt past the bottom (scroll
  // mode). Both PageView and ListView report this as overscroll at a true
  // scroll boundary regardless of platform physics, so any positive
  // overscroll observed here already means "tried to advance past the end".
  final VoidCallback? onOverscrollNext;
  // Where a page's image comes from; replaced in tests.
  final ImageProvider Function(String url) pageSource;

  const ComicPageView({
    super.key,
    required this.pageUrls,
    required this.mode,
    required this.reversePages,
    required this.initialPage,
    required this.onPageChanged,
    this.onOverscrollNext,
    this.pageSource = CachedNetworkImageProvider.new,
  });

  @override
  State<ComicPageView> createState() => ComicPageViewState();
}

class ComicPageViewState extends State<ComicPageView> {
  late PageController _pageController;
  late ScrollController _scrollController;
  late TransformationController _transformController;

  bool _zoomedToWidth = false;
  BoxConstraints? _pageConstraints;
  int _lastReportedPage = -1;

  // Scroll mode: single-finger pan is only handed to InteractiveViewer while
  // zoomed in — otherwise it stays disabled so the same drag scrolls the
  // ListView normally. See onInteractionEnd in _buildScrollMode().
  bool _scrollPanEnabled = false;

  // Streamed pages are decoded to the screen's size; the one being zoomed is
  // swapped to full size (_sharpUrl) until the zoom ends.
  late int _decodeWidth;
  String? _sharpUrl;
  late int _page = widget.initialPage;
  final _listKey = GlobalKey();
  final _itemKeys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: widget.initialPage);
    _scrollController = ScrollController()..addListener(_handleScrollProgress);
    _transformController = TransformationController()..addListener(_handleZoom);
    if (widget.mode == ReadingMode.scroll && widget.initialPage > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToInitialPage());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _decodeWidth = pageDecodeWidth(context);
    reservePageCache(_decodeWidth);
    _loadAhead();
  }

  @override
  void didUpdateWidget(ComicPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      // After the new mode has laid out, so the page controller is attached.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadAhead();
      });
    }
  }

  // ── Page images ───────────────────────────────────────────────────────────

  ImageProvider _pageImage(String url) {
    final source = widget.pageSource(url);
    if (url == _sharpUrl) return source;
    return ResizeImage(source, width: _decodeWidth);
  }

  // The page on screen in page mode. The controller is the authority once
  // attached: after a mode switch it may not match the last reported page.
  int get _visiblePage {
    if (_pageController.hasClients && _pageController.position.hasContentDimensions) {
      return _pageController.page!.round();
    }
    return _page;
  }

  // Page mode builds nothing off screen, so fetch and decode the next page
  // while this one is being read. Current first, so it isn't competing for
  // bandwidth. Failures are left for the page itself to show.
  Future<void> _loadAhead() async {
    if (widget.mode != ReadingMode.page) return;
    final page = _visiblePage;
    for (var i = page; i <= page + 1 && i < widget.pageUrls.length; i++) {
      await precacheImage(_pageImage(widget.pageUrls[i]), context, onError: (_, _) {});
      if (!mounted || _visiblePage != page) return;
    }
  }

  void _handleZoom() {
    final zoomed = _transformController.value.getMaxScaleOnAxis() > 1.01;
    final url = zoomed ? _urlInView() : null;
    if (url == _sharpUrl) return;
    final previous = _sharpUrl;
    setState(() => _sharpUrl = url);
    if (previous != null) {
      // A full-size page is large: drop it, then restore the page ahead in
      // case it was pushed out to make room.
      widget.pageSource(previous).evict();
      _loadAhead();
    }
  }

  // Only one page is ever sharpened, to bound memory: the current one in page
  // mode, the one under the middle of the view in scroll mode.
  String? _urlInView() {
    if (widget.mode == ReadingMode.page) return widget.pageUrls[_visiblePage];
    final list = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (list == null) return null;
    final middle = _transformController.toScene(list.size.center(Offset.zero)).dy;
    for (final entry in _itemKeys.entries) {
      final item = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (item == null || !item.attached) continue;
      final top = item.localToGlobal(Offset.zero, ancestor: list).dy;
      if (middle >= top && middle < top + item.size.height) {
        return _scrollUrls[entry.key];
      }
    }
    return _sharpUrl;
  }

  List<String> get _scrollUrls =>
      widget.reversePages ? widget.pageUrls.reversed.toList() : widget.pageUrls;

  // Scroll mode has no per-page callback like PageView's onPageChanged, so
  // progress (and therefore the "Reading" status/left-nav filter) was never
  // reported while scrolling — estimate the current page from scroll
  // position instead, matching what a page turn would report.
  void _handleScrollProgress() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final maxExtent = position.maxScrollExtent;
    final count = widget.pageUrls.length;
    if (count <= 1 || maxExtent <= 0) return;
    final fraction = (position.pixels / maxExtent).clamp(0.0, 1.0);
    final localPage = (fraction * (count - 1)).round();
    // _buildScrollMode() renders a pre-reversed list for manga, unlike
    // PageView (which only flips scroll direction, not item order) — remap
    // back to the original index so saved progress matches Page mode.
    final page = widget.reversePages ? (count - 1 - localPage) : localPage;
    if (page != _lastReportedPage) {
      _lastReportedPage = page;
      widget.onPageChanged(page);
    }
  }

  // Unlike PageController (constructed with initialPage above), a plain
  // ScrollController has no notion of "start at item N" — estimate a pixel
  // offset the same way _handleScrollProgress() estimates a page from an
  // offset, just inverted. Runs once after first layout, when the Sliver's
  // extrapolated maxScrollExtent becomes available.
  void _jumpToInitialPage() => _scrollToPage(widget.initialPage);

  // Shared by _jumpToInitialPage() (open-time resume) and jumpToPage()
  // (bottom-bar slider drag) — same fraction-based estimate either way.
  void _scrollToPage(int page) {
    if (!_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final count = widget.pageUrls.length;
    if (count <= 1 || maxExtent <= 0) return;
    final localPage = widget.reversePages ? (count - 1 - page) : page;
    _scrollController.jumpTo((localPage / (count - 1)) * maxExtent);
    _lastReportedPage = page;
  }

  @override
  void dispose() {
    _pageController.dispose();
    _scrollController.dispose();
    _transformController.dispose();
    super.dispose();
  }

  // ── Public API (called via GlobalKey from ReaderScreen) ───────────────────

  // In scroll mode _pageController isn't attached to anything (the ListView
  // uses _scrollController instead) — these double as the keyboard/desktop
  // "page" gesture for continuous-scroll mode, animating by one viewport.
  void nextPage() {
    if (widget.mode == ReadingMode.scroll) {
      _scrollByViewport(1);
      return;
    }
    _pageController.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void prevPage() {
    if (widget.mode == ReadingMode.scroll) {
      _scrollByViewport(-1);
      return;
    }
    _pageController.previousPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void _scrollByViewport(int direction) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target = (position.pixels + direction * position.viewportDimension * 0.9)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void jumpToPage(int page) {
    resetZoom();
    if (widget.mode == ReadingMode.page) {
      _pageController.jumpToPage(page);
    } else {
      _scrollToPage(page);
    }
  }

  void resetZoom() {
    _transformController.value = Matrix4.identity();
    _zoomedToWidth = false;
    if (_scrollPanEnabled) setState(() => _scrollPanEnabled = false);
  }

  // Double-tap: toggle between fit-whole-page (identity) and fit-to-width.
  // Scale is calculated from the current LayoutBuilder constraints assuming a
  // portrait comic page — works best in landscape orientation.
  void toggleZoom() {
    final c = _pageConstraints;
    if (c == null) return;

    if (_zoomedToWidth) {
      _transformController.value = Matrix4.identity();
      _zoomedToWidth = false;
    } else {
      // Portrait comic ≈ 2:3. When height-constrained (landscape), the displayed
      // width = containerHeight * (2/3). Scale to fill containerWidth.
      final scale = (3 * c.maxWidth / (2 * c.maxHeight)).clamp(1.0, 5.0);
      _transformController.value = Matrix4.diagonal3Values(scale, scale, 1.0);
      _zoomedToWidth = true;
    }
  }

  // ── Builders ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final child = widget.mode == ReadingMode.scroll
        ? _buildScrollMode()
        : _buildPageMode();
    if (widget.onOverscrollNext == null) return child;
    return NotificationListener<OverscrollNotification>(
      onNotification: (notification) {
        if (notification.overscroll > 0) widget.onOverscrollNext!();
        return false;
      },
      child: child,
    );
  }

  Widget _buildScrollMode() {
    final urls = _scrollUrls;
    return InteractiveViewer(
      transformationController: _transformController,
      minScale: 1.0,
      maxScale: 5.0,
      panEnabled: _scrollPanEnabled,
      onInteractionEnd: (_) {
        final zoomed = _transformController.value.getMaxScaleOnAxis() > 1.01;
        if (zoomed != _scrollPanEnabled) setState(() => _scrollPanEnabled = zoomed);
      },
      child: ListView.builder(
        key: _listKey,
        controller: _scrollController,
        itemCount: urls.length,
        itemBuilder: (context, i) => KeyedSubtree(
          key: _itemKeys.putIfAbsent(i, GlobalKey.new),
          child: ComicPageImage(
            key: ValueKey(urls[i]),
            image: _pageImage(urls[i]),
            fit: BoxFit.fitWidth,
            width: double.infinity,
            placeholder: const AspectRatio(
              aspectRatio: 0.67,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: const AspectRatio(
              aspectRatio: 0.67,
              child: Icon(Icons.broken_image, color: Colors.white24, size: 48),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageMode() {
    return PageView.builder(
      controller: _pageController,
      reverse: widget.reversePages,
      itemCount: widget.pageUrls.length,
      onPageChanged: (p) {
        _page = p;
        resetZoom();
        widget.onPageChanged(p);
        _loadAhead();
      },
      itemBuilder: (context, i) => LayoutBuilder(
        builder: (context, constraints) {
          _pageConstraints = constraints;
          return InteractiveViewer(
            transformationController: _transformController,
            minScale: 0.5,
            maxScale: 5.0,
            child: ComicPageImage(
              key: ValueKey(widget.pageUrls[i]),
              image: _pageImage(widget.pageUrls[i]),
              fit: BoxFit.contain,
              placeholder: const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              error: const Center(
                child: Icon(Icons.broken_image, color: Colors.white24, size: 64),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Local CBZ reader (raw image bytes from device)
// ─────────────────────────────────────────────────────────────────────────────

class LocalComicPageView extends StatefulWidget {
  final String filePath;
  final LocalCbzService localCbz;
  final int pageCount;
  final ReadingMode mode;
  final bool reversePages;
  final int initialPage;
  final ValueChanged<int> onPageChanged;
  // See ComicPageView.onOverscrollNext — same meaning, same detection.
  final VoidCallback? onOverscrollNext;

  const LocalComicPageView({
    super.key,
    required this.filePath,
    required this.localCbz,
    required this.pageCount,
    required this.mode,
    required this.reversePages,
    required this.initialPage,
    required this.onPageChanged,
    this.onOverscrollNext,
  });

  @override
  State<LocalComicPageView> createState() => LocalComicPageViewState();
}

class LocalComicPageViewState extends State<LocalComicPageView> {
  late PageController _pageController;
  late ScrollController _scrollController;
  late TransformationController _transformController;

  bool _zoomedToWidth = false;
  BoxConstraints? _pageConstraints;
  int _lastReportedPage = -1;

  // See ComicPageViewState._scrollPanEnabled — same fix, same reasoning.
  bool _scrollPanEnabled = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: widget.initialPage);
    _scrollController = ScrollController()..addListener(_handleScrollProgress);
    _transformController = TransformationController();
    if (widget.mode == ReadingMode.scroll && widget.initialPage > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToInitialPage());
    }
  }

  // See ComicPageViewState._handleScrollProgress() — same gap, same fix.
  // No reversal remap needed here: this widget's scroll-mode itemBuilder
  // keeps list position i as the logical page number (it only flips which
  // page's bytes are fetched per position), matching what its own PageView
  // branch already reports directly.
  void _handleScrollProgress() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final maxExtent = position.maxScrollExtent;
    final count = widget.pageCount;
    if (count <= 1 || maxExtent <= 0) return;
    final fraction = (position.pixels / maxExtent).clamp(0.0, 1.0);
    final page = (fraction * (count - 1)).round();
    if (page != _lastReportedPage) {
      _lastReportedPage = page;
      widget.onPageChanged(page);
    }
  }

  // See ComicPageViewState._jumpToInitialPage() — same fix, no reversal
  // remap needed for the same reason _handleScrollProgress() above doesn't.
  void _jumpToInitialPage() => _scrollToPage(widget.initialPage);

  // Shared by _jumpToInitialPage() (open-time resume) and jumpToPage()
  // (bottom-bar slider drag) — same fraction-based estimate either way.
  void _scrollToPage(int page) {
    if (!_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final count = widget.pageCount;
    if (count <= 1 || maxExtent <= 0) return;
    _scrollController.jumpTo((page / (count - 1)) * maxExtent);
    _lastReportedPage = page;
  }

  @override
  void dispose() {
    _pageController.dispose();
    _scrollController.dispose();
    _transformController.dispose();
    super.dispose();
  }

  // ── Public API ────────────────────────────────────────────────────────────

  // See ComicPageViewState.nextPage()/prevPage() — same scroll-mode handling.
  void nextPage() {
    if (widget.mode == ReadingMode.scroll) {
      _scrollByViewport(1);
      return;
    }
    _pageController.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void prevPage() {
    if (widget.mode == ReadingMode.scroll) {
      _scrollByViewport(-1);
      return;
    }
    _pageController.previousPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void _scrollByViewport(int direction) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target = (position.pixels + direction * position.viewportDimension * 0.9)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void jumpToPage(int page) {
    resetZoom();
    if (widget.mode == ReadingMode.page) {
      _pageController.jumpToPage(page);
    } else {
      _scrollToPage(page);
    }
  }

  void resetZoom() {
    _transformController.value = Matrix4.identity();
    _zoomedToWidth = false;
    if (_scrollPanEnabled) setState(() => _scrollPanEnabled = false);
  }

  void toggleZoom() {
    final c = _pageConstraints;
    if (c == null) return;

    if (_zoomedToWidth) {
      _transformController.value = Matrix4.identity();
      _zoomedToWidth = false;
    } else {
      final scale = (3 * c.maxWidth / (2 * c.maxHeight)).clamp(1.0, 5.0);
      _transformController.value = Matrix4.diagonal3Values(scale, scale, 1.0);
      _zoomedToWidth = true;
    }
  }

  // ── Builders ──────────────────────────────────────────────────────────────

  // Reads each page's bytes on demand rather than holding the whole issue's
  // worth of decoded images at once — see reader_screen.dart's
  // LocalReaderScreen._load() for why (BUG-020, archive/bugs-fixed-archive.md).
  Uint8List _pageAt(int index) => widget.localCbz.readPage(widget.filePath, index);

  // Flutter decodes Image.memory at the source image's full native
  // resolution by default. Local CBZ scans can run well past the device's
  // own display resolution (e.g. this fix was written against a 1988x3056px
  // scan — a ~24MB raw bitmap per page once decoded), and holding several of
  // those at once was part of what pushed a large issue over this tablet's
  // available RAM (BUG-020). Capping cacheWidth to the device's own physical
  // pixel width decodes directly at a size that's actually useful for
  // unzoomed viewing — never smaller than the screen, so no loss of
  // sharpness in the common case, but never wastefully larger than the
  // screen either.
  int _cacheWidth(BuildContext context) {
    final physicalWidth = MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);
    return physicalWidth.round();
  }

  @override
  Widget build(BuildContext context) {
    final child = _buildContent(context);
    if (widget.onOverscrollNext == null) return child;
    return NotificationListener<OverscrollNotification>(
      onNotification: (notification) {
        if (notification.overscroll > 0) widget.onOverscrollNext!();
        return false;
      },
      child: child,
    );
  }

  Widget _buildContent(BuildContext context) {
    final cacheWidth = _cacheWidth(context);

    if (widget.mode == ReadingMode.scroll) {
      return InteractiveViewer(
        transformationController: _transformController,
        minScale: 1.0,
        maxScale: 5.0,
        panEnabled: _scrollPanEnabled,
        onInteractionEnd: (_) {
          final zoomed = _transformController.value.getMaxScaleOnAxis() > 1.01;
          if (zoomed != _scrollPanEnabled) setState(() => _scrollPanEnabled = zoomed);
        },
        child: ListView.builder(
          controller: _scrollController,
          itemCount: widget.pageCount,
          itemBuilder: (context, i) {
            final index = widget.reversePages ? widget.pageCount - 1 - i : i;
            return Image.memory(
              _pageAt(index),
              fit: BoxFit.fitWidth,
              width: double.infinity,
              cacheWidth: cacheWidth,
            );
          },
        ),
      );
    }

    return PageView.builder(
      controller: _pageController,
      reverse: widget.reversePages,
      itemCount: widget.pageCount,
      onPageChanged: (p) {
        resetZoom();
        widget.onPageChanged(p);
      },
      itemBuilder: (context, i) => LayoutBuilder(
        builder: (context, constraints) {
          _pageConstraints = constraints;
          return InteractiveViewer(
            transformationController: _transformController,
            minScale: 0.5,
            maxScale: 5.0,
            child: Image.memory(_pageAt(i), fit: BoxFit.contain, cacheWidth: cacheWidth),
          );
        },
      ),
    );
  }
}
