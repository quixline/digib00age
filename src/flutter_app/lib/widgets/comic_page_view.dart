// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/local_cbz_service.dart';
import '../services/pixel_budget.dart';
import '../services/server_images.dart';
import '../services/unpacked_page_image.dart';
import 'comic_page_image.dart';
import 'fitted_page.dart';
import 'page_scroll_list.dart';
import 'reader_fit.dart';
import 'reader_zoom.dart';

enum ReadingMode { scroll, page }

extension ReadingModeFit on ReadingMode {
  /// What a mode starts on: a page at a time fits the page, a column fits the
  /// width. Each mode keeps its own fit (v2.13 Item 7).
  ReaderFit get defaultFit =>
      this == ReadingMode.scroll ? ReaderFit.width : ReaderFit.page;
}

// An attempt to go on past the last page: a swipe in page mode, a scroll down
// in scroll mode (not sideways along a page wider than the screen).
bool _pastTheEnd(OverscrollNotification n, ReadingMode mode) =>
    n.overscroll > 0 &&
    (mode == ReadingMode.page || n.metrics.axis == Axis.vertical);

// ─────────────────────────────────────────────────────────────────────────────
// Server-mode reader (URL-based pages)
// ─────────────────────────────────────────────────────────────────────────────

/// A page from the server, refused before it is decoded if it has too many
/// pixels (v2.17 Item 2), and fetched no bigger than a page can be (v2.17
/// Item 5).
ImageProvider serverPage(String url) =>
    PixelBudgetImage(
        CachedNetworkImageProvider(url, cacheManager: serverPageCache));

class ComicPageView extends StatefulWidget {
  final List<String> pageUrls;
  final ReadingMode mode;
  // How big a page is drawn; null is the mode's own start (ReadingMode.defaultFit).
  final ReaderFit? fit;
  final int initialPage;
  final ValueChanged<int> onPageChanged;
  // Fired when the reader tries to go past the last page — a forward swipe
  // past the end (page mode) or a scroll attempt past the bottom (scroll
  // mode). Both PageView and ListView report this as overscroll at a true
  // scroll boundary regardless of platform physics, so any positive
  // overscroll observed here already means "tried to advance past the end".
  final VoidCallback? onOverscrollNext;
  // Reports whether the page is zoomed, so the tap zones can offer double-tap
  // to zoom out.
  final ValueChanged<bool>? onZoomChanged;
  // Where a page's image comes from; replaced in tests.
  final ImageProvider Function(String url) pageSource;

  const ComicPageView({
    super.key,
    required this.pageUrls,
    required this.mode,
    this.fit,
    required this.initialPage,
    required this.onPageChanged,
    this.onOverscrollNext,
    this.onZoomChanged,
    this.pageSource = serverPage,
  });

  @override
  State<ComicPageView> createState() => ComicPageViewState();
}

class ComicPageViewState extends State<ComicPageView>
    with ReaderZoom, PageFitting {
  late PageController _pageController;
  late ScrollController _scrollController;

  BoxConstraints? _pageConstraints;

  // Streamed pages are decoded to the screen's size; the one being zoomed is
  // swapped to full size (_sharpUrl) until the zoom ends.
  late int _decodeWidth;
  String? _sharpUrl;
  late int _page = widget.initialPage;
  final _listKey = GlobalKey<PageScrollListState>();

  ReaderFit _fitOf(ComicPageView w) => w.fit ?? w.mode.defaultFit;

  @override
  ReaderFit get currentFit => _fitOf(widget);

  @override
  int get visiblePageIndex => _visiblePage;

  @override
  void initState() {
    super.initState();
    _pageController = _newPageController();
    _scrollController = ScrollController(keepScrollOffset: false);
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
      _page = widget.initialPage;
      if (widget.mode == ReadingMode.page) {
        _openPageModeAtCurrentPage();
      }
      // After the new mode has laid out, so the page controller is attached.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadAhead();
      });
    } else if (_fitOf(oldWidget) != currentFit) {
      _fitChanged();
    }
  }

  // A change of fit keeps the page being read at the top of the window.
  void _fitChanged() {
    resetZoom();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.mode == ReadingMode.scroll) {
        if (sideways.hasClients) sideways.jumpTo(0);
        _listKey.currentState?.jumpTo(_page);
      }
      _loadAhead();
    });
  }

  // ── Page images ───────────────────────────────────────────────────────────

  ImageProvider _pageImage(String url) {
    final source = widget.pageSource(url);
    // Actual size needs the picture's own pixels.
    if (url == _sharpUrl || currentFit == ReaderFit.actual) return source;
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

  @override
  void onZoomedChanged(bool zoomed) => widget.onZoomChanged?.call(zoomed);

  // Sharpening waits for the fingers to lift, so decoding the full-size page
  // can't interrupt a pinch.
  @override
  void onZoomSettled() {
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
    final middle = zoomController.toScene(list.size.center(Offset.zero)).dy;
    final index = _listKey.currentState!.indexAt(middle);
    return index == null ? _sharpUrl : widget.pageUrls[index];
  }

  // Page mode starts at the current page, not the one the issue opened on.
  PageController _newPageController() =>
      PageController(initialPage: widget.initialPage);

  void _openPageModeAtCurrentPage() {
    _pageController.dispose();
    _pageController = _newPageController();
    _page = widget.initialPage;
  }

  @override
  void dispose() {
    _pageController.dispose();
    _scrollController.dispose();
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
    _page = page;
    if (widget.mode == ReadingMode.page) {
      _pageController.jumpToPage(page);
    } else {
      if (sideways.hasClients) sideways.jumpTo(0);
      _listKey.currentState?.jumpTo(page);
    }
  }

  // Double-tap: zoom out if zoomed at all, otherwise fit to width. The scale
  // comes from the current LayoutBuilder constraints assuming a portrait comic
  // page — works best in landscape orientation.
  void toggleZoom() {
    if (zoomed) {
      resetZoom();
      return;
    }
    final c = _pageConstraints;
    if (c == null) return;
    // Portrait comic ≈ 2:3. When height-constrained (landscape), the displayed
    // width = containerHeight * (2/3). Scale to fill containerWidth.
    final scale = (3 * c.maxWidth / (2 * c.maxHeight)).clamp(1.0, ReaderZoom.maxZoom);
    zoomController.value = Matrix4.diagonal3Values(scale, scale, 1.0);
  }

  // ── Builders ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final child = zoomArea(
      child: widget.mode == ReadingMode.scroll ? _buildScrollMode() : _buildPageMode(),
    );
    if (widget.onOverscrollNext == null) return child;
    return NotificationListener<OverscrollNotification>(
      onNotification: (notification) {
        if (_pastTheEnd(notification, widget.mode)) widget.onOverscrollNext!();
        return false;
      },
      child: child,
    );
  }

  Widget _buildScrollMode() {
    final urls = widget.pageUrls;
    return InteractiveViewer(
      transformationController: zoomController,
      maxScale: ReaderZoom.maxZoom,
      scaleEnabled: false,
      // Pan is only the viewer's while zoomed, so an unzoomed drag scrolls.
      panEnabled: zoomed && !pinching,
      child: LayoutBuilder(
        builder: (context, constraints) => scrollColumn(
          constraints,
          PageScrollList(
            key: _listKey,
            controller: _scrollController,
            physics: pinching ? const NeverScrollableScrollPhysics() : null,
            itemCount: urls.length,
            initialIndex: widget.initialPage,
            onIndexChanged: (i) {
              _page = i;
              widget.onPageChanged(i);
            },
            itemBuilder: (context, i) => scrollPage(
              constraints,
              i,
              _pageImage(urls[i]),
              key: ValueKey(urls[i]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageMode() {
    return PageView.builder(
      controller: _pageController,
      // Zoomed, or with a page bigger than the screen, a drag moves around the
      // page rather than turning it.
      physics: zoomed || pinching || pageOverflows
          ? const NeverScrollableScrollPhysics()
          : null,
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
          return fittedPage(
            constraints,
            i,
            _pageImage(widget.pageUrls[i]),
            key: ValueKey(widget.pageUrls[i]),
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
  // See ComicPageView.fit.
  final ReaderFit? fit;
  final int initialPage;
  final ValueChanged<int> onPageChanged;
  // See ComicPageView.onOverscrollNext — same meaning, same detection.
  final VoidCallback? onOverscrollNext;
  // Reports whether the page is zoomed, so the tap zones can offer double-tap
  // to zoom out.
  final ValueChanged<bool>? onZoomChanged;

  const LocalComicPageView({
    super.key,
    required this.filePath,
    required this.localCbz,
    required this.pageCount,
    required this.mode,
    this.fit,
    required this.initialPage,
    required this.onPageChanged,
    this.onOverscrollNext,
    this.onZoomChanged,
  });

  @override
  State<LocalComicPageView> createState() => LocalComicPageViewState();
}

class LocalComicPageViewState extends State<LocalComicPageView>
    with ReaderZoom, PageFitting {
  late PageController _pageController;
  late ScrollController _scrollController;

  BoxConstraints? _pageConstraints;
  final _listKey = GlobalKey<PageScrollListState>();
  late int _page = widget.initialPage;

  ReaderFit _fitOf(LocalComicPageView w) => w.fit ?? w.mode.defaultFit;

  @override
  ReaderFit get currentFit => _fitOf(widget);

  // The page on screen in page mode. The controller is the authority once
  // attached: after a mode switch it may not match the last reported page.
  @override
  int get visiblePageIndex {
    if (_pageController.hasClients && _pageController.position.hasContentDimensions) {
      return _pageController.page!.round();
    }
    return _page;
  }

  @override
  void initState() {
    super.initState();
    _pageController = _newPageController();
    _scrollController = ScrollController(keepScrollOffset: false);
  }

  // See ComicPageViewState._newPageController().
  PageController _newPageController() =>
      PageController(initialPage: widget.initialPage);

  @override
  void didUpdateWidget(LocalComicPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _page = widget.initialPage;
      if (widget.mode == ReadingMode.page) {
        _pageController.dispose();
        _pageController = _newPageController();
      }
    } else if (_fitOf(oldWidget) != currentFit) {
      // A change of fit keeps the page being read at the top of the window.
      resetZoom();
      if (widget.mode == ReadingMode.scroll) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (sideways.hasClients) sideways.jumpTo(0);
          _listKey.currentState?.jumpTo(_page);
        });
      }
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void onZoomedChanged(bool zoomed) => widget.onZoomChanged?.call(zoomed);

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
    _page = page;
    if (widget.mode == ReadingMode.page) {
      _pageController.jumpToPage(page);
    } else {
      if (sideways.hasClients) sideways.jumpTo(0);
      _listKey.currentState?.jumpTo(page);
    }
  }

  // See ComicPageViewState.toggleZoom().
  void toggleZoom() {
    if (zoomed) {
      resetZoom();
      return;
    }
    final c = _pageConstraints;
    if (c == null) return;
    final scale = (3 * c.maxWidth / (2 * c.maxHeight)).clamp(1.0, ReaderZoom.maxZoom);
    zoomController.value = Matrix4.diagonal3Values(scale, scale, 1.0);
  }

  // ── Builders ──────────────────────────────────────────────────────────────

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
    final child = zoomArea(child: _buildContent(context));
    if (widget.onOverscrollNext == null) return child;
    return NotificationListener<OverscrollNotification>(
      onNotification: (notification) {
        if (_pastTheEnd(notification, widget.mode)) widget.onOverscrollNext!();
        return false;
      },
      child: child,
    );
  }

  Widget _buildContent(BuildContext context) {
    final cacheWidth = _cacheWidth(context);
    // Each page's bytes are read when it is wanted, rather than holding the
    // whole issue's worth of decoded images at once — see reader_screen.dart's
    // LocalReaderScreen._load() for why (BUG-020). A CBR's pages are unpacked
    // first (v2.9 Item 4), and a big CBZ page is read on another thread, so
    // every page is waited for and none holds up the screen (v2.17 Item 1).
    final actual = currentFit == ReaderFit.actual;
    ImageProvider pageImage(int i) {
      final ImageProvider source =
          UnpackedPageImage(widget.localCbz, widget.filePath, i);
      // Actual size needs the picture's own pixels.
      return actual ? source : ResizeImage(source, width: cacheWidth);
    }

    if (widget.mode == ReadingMode.scroll) {
      return InteractiveViewer(
        transformationController: zoomController,
        maxScale: ReaderZoom.maxZoom,
        scaleEnabled: false,
        panEnabled: zoomed && !pinching,
        child: LayoutBuilder(
          builder: (context, constraints) => scrollColumn(
            constraints,
            PageScrollList(
              key: _listKey,
              controller: _scrollController,
              physics: pinching ? const NeverScrollableScrollPhysics() : null,
              itemCount: widget.pageCount,
              initialIndex: widget.initialPage,
              onIndexChanged: (i) {
                _page = i;
                widget.onPageChanged(i);
              },
              // A page takes up room before it is decoded; at no height the list
              // would build, and decode, far more pages than are on screen.
              itemBuilder: (context, i) =>
                  scrollPage(constraints, i, pageImage(i)),
            ),
          ),
        ),
      );
    }

    return PageView.builder(
      controller: _pageController,
      // Zoomed, or with a page bigger than the screen, a drag moves around the
      // page rather than turning it.
      physics: zoomed || pinching || pageOverflows
          ? const NeverScrollableScrollPhysics()
          : null,
      itemCount: widget.pageCount,
      onPageChanged: (p) {
        _page = p;
        resetZoom();
        widget.onPageChanged(p);
      },
      itemBuilder: (context, i) => LayoutBuilder(
        builder: (context, constraints) {
          _pageConstraints = constraints;
          return fittedPage(constraints, i, pageImage(i));
        },
      ),
    );
  }
}
