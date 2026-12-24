import 'package:flutter/material.dart';
import '../models/series.dart';
import '../route_observer.dart';
import '../services/api_service.dart';
import '../services/settings_service.dart';
import '../services/sorting.dart';
import '../theme/tokens.dart';

import '../widgets/az_rail.dart';
import '../widgets/card_face.dart';
import '../widgets/cover_card.dart';
import '../widgets/nav_rail.dart' show NavKind;
import '../widgets/page_backdrop.dart';
import '../widgets/pagination_bar.dart';
import '../widgets/pill_button.dart';
import '../widgets/sort_bar.dart';
import 'series_detail_screen.dart' show SeriesRoute;
import '../widgets/view_toggle_button.dart';

class BrowseFilter {
  final NavKind kind;
  final int? tabId;
  final String label; // eyebrow text, e.g. "All", "Unread", a library name
  // Set when reached from a genre, format, writer or artist on a series or
  // issue page: what the server narrows the library by (a writer or artist is
  // asked for by their id).
  final String? field;
  final String? value;

  const BrowseFilter(
      {required this.kind,
      this.tabId,
      required this.label,
      this.field,
      this.value});
}

enum ViewMode { grid, list }

class BrowseScreen extends StatefulWidget {
  final ApiService api;
  final SettingsService settings;
  final BrowseFilter filter;
  final ViewMode viewMode;
  final ValueChanged<ViewMode> onViewModeChanged;
  // Bumped by ShellScreen when a route on the root navigator (reader, settings)
  // is popped back to it. Read state changes there, and this screen stays
  // mounted underneath, so it must re-fetch quietly.
  final Listenable? refreshSignal;

  const BrowseScreen({
    super.key,
    required this.api,
    required this.settings,
    required this.filter,
    required this.viewMode,
    required this.onViewModeChanged,
    this.refreshSignal,
  });

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> with RouteAware {
  // Everything the screen lists, and what the sort bar keeps of it in its
  // order (v2.18 Item 7).
  List<Series> _all = [];
  List<Series> _items = [];
  late SortSetting _sort = SortSetting.fromJsonText(
      widget.settings.sortFor(_sortScreen), serverSorts, SortSetting.serverStart);
  bool _loading = true;
  String? _error;
  int _currentPage = 1;
  // The A-Z side bar: each item's letter, the letter last jumped to, and the
  // card it went to.
  List<String> _letters = [];
  String? _picked;
  final _scroll = ScrollController();
  final _target = GlobalKey();
  SliverGridDelegateWithFixedCrossAxisCount? _grid;

  @override
  void initState() {
    super.initState();
    _load();
    widget.settings.itemsPerPageNotifier.addListener(_onItemsPerPageChanged);
    widget.refreshSignal?.addListener(_onRefreshSignal);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) contentRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    contentRouteObserver.unsubscribe(this);
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    widget.settings.itemsPerPageNotifier.removeListener(_onItemsPerPageChanged);
    _scroll.dispose();
    super.dispose();
  }

  // Read state changes on the screens pushed over this one (series -> issue ->
  // reader), and this screen stays mounted underneath, so its list would
  // otherwise stay as it was when it was built (e.g. a series you just finished
  // an issue in wouldn't appear under Reading until a pull-to-refresh).
  @override
  void didPopNext() => _load(silent: true);

  void _onRefreshSignal() => _load(silent: true);

  // Settings is pushed on the root navigator, so this screen stays mounted
  // underneath — a page-size change needs to be picked up live rather than
  // waiting for a nav-rail reselection that would recreate this screen.
  void _onItemsPerPageChanged() {
    if (mounted) setState(() => _picked = null);
  }

  // silent: a background refresh after returning to this screen — no spinner,
  // keeps the current page, and leaves the list as it was if the fetch fails.
  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() { _loading = true; _error = null; });
    try {
      final f = widget.filter;
      // Custom tabs are the only case that needs its own server-scoped fetch
      // (folder/favourites-scoped, not a subset of the same "All" pool).
      // Everything else fetches the full unfiltered library once and
      // filters client-side by each series' own format_group — mirroring
      // frontend/js/app.js's getFilteredLibrary() exactly. The backend's
      // `group=` query param filters at the ISSUE level before grouping by
      // series name, which fragments any series with mixed format_group
      // values across its issues (e.g. a Series-format run containing one
      // stray Singles-tagged special) into a phantom extra "singles" entry
      // that doesn't exist from the web's (correct) per-series-group point
      // of view — client-side filtering avoids that entirely.
      List<Series> list = f.kind == NavKind.library
          ? await widget.api.getLibrary(tabId: f.tabId)
          : await widget.api.getLibrary(field: f.field, value: f.value);
      switch (f.kind) {
        case NavKind.singles:
          list = list.where((s) => s.formatGroup == 'Singles').toList();
          break;
        case NavKind.series:
          list = list.where((s) => s.formatGroup == 'Series').toList();
          break;
        // Read-state filters use the server's match_* flags (the one place the
        // rule lives — backend/series_order.py series_status_flags), applied
        // over the full "All" list exactly like the web sidebar's
        // Unread/Reading/Read shortcuts. No rule is re-derived here any more:
        // this app used to carry its own copy, which drifted from the web's.
        case NavKind.unread:
          list = list.where((s) => s.matchUnread).toList();
          break;
        case NavKind.reading:
          list = list.where((s) => s.matchReading).toList();
          break;
        case NavKind.read:
          list = list.where((s) => s.matchRead).toList();
          break;
        case NavKind.all:
        case NavKind.library:
        case NavKind.home:
        case NavKind.local: // its own screen, never listed here
          break;
      }
      if (!mounted) return;
      setState(() {
        _all = list;
        _sortItems();
        _loading = false;
        _error = null;
        if (!silent) {
          _currentPage = 1;
          _picked = null;
        }
      });
    } catch (e) {
      if (!silent && mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  // Which screen's sort this is: each list and library keeps its own.
  String get _sortScreen {
    final f = widget.filter;
    if (f.field != null) return 'field';
    return f.kind == NavKind.library ? 'library_${f.tabId}' : f.kind.name;
  }

  // The letters only mean something A to Z.
  void _sortItems() {
    _items = organiseSeries(_all, _sort);
    _letters = _sort.sort == SortKey.alpha
        ? [for (final s in _items) azLetter(s.name)]
        : const [];
  }

  void _setSort(SortSetting next) {
    widget.settings.keepSort(_sortScreen, next.toJsonText());
    setState(() {
      _sort = next;
      _sortItems();
      _currentPage = 1;
      _picked = null;
    });
  }

  // Mirrors frontend/js/app.js's isFlatSurface(): All, a custom library,
  // and the read-state shortcuts (which all operate on the All pool, just
  // pre-filtered) show the grand total of *individual comics* — series
  // count toward that total by their full issue_count, not as one card
  // each. Series/Singles show a plain card count instead.
  bool get _isFlatCount {
    switch (widget.filter.kind) {
      case NavKind.all:
      case NavKind.library:
      case NavKind.unread:
      case NavKind.reading:
      case NavKind.read:
        return true;
      case NavKind.series:
      case NavKind.singles:
      case NavKind.home:
      case NavKind.local:
        return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: PageBackdrop()),
        _buildContent(context),
      ],
    );
  }

  // The page holding the letter's first title, then down to it.
  void _jumpTo(String letter) {
    final index = _letters.indexOf(letter);
    if (index < 0) return;
    final perPage = widget.settings.itemsPerPage;
    setState(() {
      _currentPage = index ~/ perPage + 1;
      _picked = letter;
    });
    azReveal(_scroll, _target, _offsetOf(index % perPage));
  }

  // How far down the page its [index]th item is: exact in a grid, and no more
  // than it is in a list, whose rows are at least as tall as their covers.
  double _offsetOf(int index) {
    if (widget.viewMode == ViewMode.list) {
      return index * (RowFace.coverHeight + 2 + 8);
    }
    final grid = _grid;
    if (grid == null) return 0;
    return (index ~/ grid.crossAxisCount) *
        (grid.mainAxisExtent! + grid.mainAxisSpacing);
  }

  // Which of the items are on the page shown.
  ({int start, int end, int pages}) _pageRange() {
    final perPage = widget.settings.itemsPerPage;
    final pages = (_items.length / perPage).ceil().clamp(1, 1 << 30);
    _currentPage = _currentPage.clamp(1, pages);
    final start = (_currentPage - 1) * perPage;
    return (
      start: start,
      end: (start + perPage).clamp(0, _items.length),
      pages: pages,
    );
  }

  bool get _hasRail => !_loading && _error == null && azUseful(_letters);

  Widget _buildContent(BuildContext context) {
    final content = _buildPage(context);
    if (!_hasRail) return content;
    final page = _pageRange();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: content),
        AzRail(
          present: _letters.toSet(),
          here: _letters.sublist(page.start, page.end).toSet(),
          picked: _picked,
          onJump: _jumpTo,
        ),
      ],
    );
  }

  // Everything but the side bar: the heading, the items and the page buttons.
  Widget _buildPage(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.filter.field != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: PillButton(
                  label: '← Back', onTap: () => Navigator.of(context).pop()),
            ),
          ),
        Container(
          padding: EdgeInsets.fromLTRB(20, 16, _hasRail ? 8 : 20, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.filter.label.toUpperCase(), style: AppText.of(context).eyebrow()),
                    const SizedBox(height: 2),
                    Text(_countLabel(), style: AppText.of(context).countBig()),
                  ],
                ),
              ),
              ViewToggleButton(
                icon: Icons.grid_view,
                active: widget.viewMode == ViewMode.grid,
                onTap: () => widget.onViewModeChanged(ViewMode.grid),
              ),
              const SizedBox(width: 8),
              ViewToggleButton(
                icon: Icons.view_list,
                active: widget.viewMode == ViewMode.list,
                onTap: () => widget.onViewModeChanged(ViewMode.list),
              ),
            ],
          ),
        ),
        if (!_loading && _error == null && _all.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(20, 0, _hasRail ? 8 : 20, 14),
            child: SortBar(
              value: _sort,
              sorts: serverSorts,
              options: seriesSortOptions(_all),
              onChanged: _setSort,
            ),
          ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  String _countLabel() {
    final n = _isFlatCount
        ? _items.fold<int>(0, (sum, s) => sum + (s.issueCount > 0 ? s.issueCount : 1))
        : _items.length;
    final str = n.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (m) => ',',
    );
    return '$str Title${n == 1 ? '' : 's'}';
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              Theme.of(context).brightness == Brightness.light
                  ? 'assets/logo/logo-light.png'
                  : 'assets/logo/logo-dark.png',
              height: 56,
            ),
            const SizedBox(height: 12),
            const Text('No results', style: TextStyle(color: Colors.white38)),
          ],
        ),
      );
    }

    final page = _pageRange();
    final pageItems = _items.sublist(page.start, page.end);
    final picked = _picked;
    final ringed = picked == null
        ? -1
        : _letters.sublist(page.start, page.end).indexOf(picked);

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: widget.viewMode == ViewMode.grid
                ? _buildGrid(pageItems, ringed)
                : _buildList(pageItems, ringed),
          ),
        ),
        PaginationBar(
          currentPage: _currentPage,
          totalPages: page.pages,
          onPageChanged: (p) => setState(() {
            _currentPage = p;
            _picked = null;
          }),
        ),
      ],
    );
  }

  Widget _buildGrid(List<Series> items, int ringed) {
    final right = _hasRail ? 4.0 : 20.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final grid = _grid = cardGridDelegate(
          constraints.maxWidth - 20 - right,
          (width) => CoverCard.heightFor(context, width),
        );
        return GridView.builder(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(20, 0, right, 40),
          gridDelegate: grid,
          itemCount: items.length,
          itemBuilder: (context, i) => CoverCard(
            key: i == ringed ? _target : null,
            data: _cardFor(context, items[i], ringed: i == ringed),
          ),
        );
      },
    );
  }

  Widget _buildList(List<Series> items, int ringed) {
    return ListView.separated(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(20, 0, _hasRail ? 4 : 20, 40),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) => CoverListRow(
        key: i == ringed ? _target : null,
        data: _cardFor(context, items[i], ringed: i == ringed),
      ),
    );
  }

  CoverCardData _cardFor(BuildContext context, Series s,
      {bool ringed = false}) {
    final isSingle = s.formatGroup == 'Singles';
    final credLabel = [
      if (s.publisher != null) s.publisher!,
      if (s.writers.isNotEmpty) s.writers.first,
    ].join(' · ');

    return CoverCardData(
      title: s.name,
      year: s.year?.toString(),
      count: libraryCount(s),
      coverUrl: '${widget.api.baseUrl}${s.coverPath}',
      state: s.readState,
      progressPercent: s.progressPercent,
      favourite: s.favorites,
      flagged: s.flagged,
      unreadCount: isSingle ? 0 : s.unreadCount,
      summary: s.summary,
      genres: s.genres,
      rating: s.personalRating,
      credLabel: credLabel,
      ringed: ringed,
      onTap: () {
        if (isSingle) {
          Navigator.of(context).pushNamed('/issue', arguments: s.seriesAnchorId);
        } else {
          // A series opened from a narrowed list shows only what matches.
          final field = widget.filter.field;
          Navigator.of(context).pushNamed('/series',
              arguments: field == null
                  ? s.seriesAnchorId
                  : SeriesRoute(s.seriesAnchorId,
                      field: field, value: widget.filter.value));
        }
      },
    );
  }
}
