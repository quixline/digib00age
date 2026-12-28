import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../models/custom_tab.dart';
import '../services/api_service.dart';
import '../services/settings_service.dart';
import '../services/local_cbz_service.dart';
import '../services/download_service.dart';
import '../services/sync_service.dart';
import '../services/sync_store.dart';
import '../services/device_library.dart';
import '../services/file_catalogue.dart';
import '../services/file_details.dart';
import '../services/device_folders.dart';
import '../services/folder_service.dart';
import '../services/download_mover.dart';
import '../services/local_files.dart';
import '../services/match_service.dart';
import '../services/match_store.dart';
import '../models/local_file.dart';
import '../route_observer.dart';
import '../theme/tokens.dart';
import '../widgets/app_header.dart';
import '../widgets/comic_search_delegate.dart';
import '../widgets/nav_rail.dart';
import '../widgets/on_app_resume.dart';
import '../widgets/pick_device_comic.dart';
import 'local_files_screen.dart';
import 'reader_screen.dart' show LocalReaderArgs;
import 'home_screen.dart';
import 'browse_screen.dart';
import 'folder_screen.dart';
import 'series_detail_screen.dart';
import 'issue_detail_screen.dart';
import '../services/error_log.dart';
import '../services/issue_pages.dart';

class ShellScreen extends StatefulWidget {
  final ApiService api;
  final SettingsService settings;
  final LocalCbzService localCbz;
  final DownloadService downloads;
  final SyncService syncService;
  final SyncStore syncStore;
  final DeviceLibrary library;
  final FileCatalogue files;
  /// The server's saved answers about device files.
  final MatchStore matches;
  /// The app uses the default; tests pass their own.
  final FileDetailsReader? details;
  /// The server's pages kept for comics on this device (v2.18 Item 6).
  final IssuePageStore? issuePages;
  final bool startOnLocalFiles;
  /// Completes once the device's saved lists are ready to be shown.
  final Future<void>? ready;

  const ShellScreen({
    super.key,
    required this.api,
    required this.settings,
    required this.localCbz,
    required this.downloads,
    required this.syncService,
    required this.syncStore,
    required this.library,
    required this.files,
    required this.matches,
    this.details,
    this.issuePages,
    this.startOnLocalFiles = false,
    this.ready,
  });

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

const _localTarget = (kind: NavKind.local, tabId: null);

class _ShellScreenState extends State<ShellScreen> with RouteAware {
  final _contentNavKey = GlobalKey<NavigatorState>();
  // Bumped when the reader/settings (root navigator) is popped back to this
  // screen, so the visible Browse or Local files list re-fetches quietly.
  final _libraryRefresh = ValueNotifier<int>(0);
  final _online = ValueNotifier<bool>(false);
  // Local files' own search, for the header's search while that page is showing.
  final _localSearch = SearchHook();

  late final _folders = FolderService(
      DeviceFolders(onAndroid: widget.localCbz.canPickFiles), widget.files);
  late final _localFiles = LocalFilesService(
    folders: _folders,
    settings: widget.settings,
    downloads: widget.downloads,
    syncStore: widget.syncStore,
    library: widget.library,
    files: widget.files,
    localCbz: widget.localCbz,
    matches: widget.matches,
  );
  late final _details =
      widget.details ?? FileDetailsReader(widget.localCbz, widget.files);
  // Needs the links, to hand a download's place to its file.
  late final _mover = switch (widget.syncService.copies) {
    final copies? => DownloadMover(
        downloads: widget.downloads,
        folders: _folders,
        files: widget.files,
        details: _details,
        copies: copies,
      ),
    null => null,
  };
  late final _matcher = MatchService(
    api: widget.api,
    settings: widget.settings,
    downloads: widget.downloads,
    syncStore: widget.syncStore,
    local: _localFiles,
    matches: widget.matches,
    copies: widget.syncService.copies,
  );

  bool _loading = true;
  bool? _collapsedOverride;
  late NavTarget _active =
      widget.startOnLocalFiles ? _localTarget : homeTarget;
  List<CustomTabInfo> _customTabs = [];
  ViewMode _viewMode = ViewMode.grid;
  // Counts connection checks, so that only the latest one's answer is used.
  int _check = 0;
  // Counts sections picked, to tell whether one was since a page was opened.
  int _selections = 0;

  @override
  void initState() {
    super.initState();
    _checkAndLoad();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _libraryRefresh.dispose();
    _online.dispose();
    super.dispose();
  }

  // Fires when a route pushed on top of this screen (reader, settings) is
  // popped back to it — mirrors the old LibraryScreen's use of RouteAware
  // (v2.5 Item 3): this screen is only pushed once at app start, so its own
  // initState() never re-runs on back-navigation.
  @override
  void didPopNext() {
    _libraryRefresh.value++;
    _checkAndLoad();
  }

  Future<void> _checkAndLoad() async {
    final check = ++_check;
    await widget.ready;
    // Before anything else, and with or without the server: answers from a
    // server no longer set mustn't show.
    var changed = await _matcher.forgetIfServerChanged();
    // And matches saved earlier are linked, so that reading offline counts.
    changed |= await widget.syncService.copies?.reconcile() ?? false;
    if (changed && mounted) _libraryRefresh.value++;
    final online = await widget.api.checkConnection();
    if (!mounted || check != _check) return;
    if (!online) {
      final wasOnline = _online.value;
      setState(() {
        _loading = false;
        _customTabs = widget.settings.savedTabs;
      });
      _online.value = false;
      _showLocalFiles(closePages: wasOnline);
      return;
    }
    var tabs = widget.settings.savedTabs;
    try {
      tabs = await widget.api.getNavConfig();
      widget.settings.savedTabs = tabs;
    } catch (e) {
      ErrorLog.warn('server', "Couldn't load the library tabs; the saved names are used", e);
      // The names last seen will do.
    }
    if (!mounted || check != _check) return;
    setState(() {
      _loading = false;
      _customTabs = tabs;
    });
    _online.value = true;
    _sync(); // best-effort, fire-and-forget
  }

  Future<void> _sync() async {
    await widget.syncService.syncAndRefresh();
    // Downloads may have been brought up to date.
    _reloadLocalFiles();
    if (await _matcher.checkAll()) _reloadLocalFiles();
    // The check may have queued places read on this device.
    if ((await widget.syncService.syncNow()).hadWork) _reloadLocalFiles();
  }

  void _reloadLocalFiles() {
    if (mounted && _active.kind == NavKind.local) _libraryRefresh.value++;
  }

  // Without the server, Local files is the only page there is.
  void _showLocalFiles({required bool closePages}) {
    if (_active.kind != NavKind.local) {
      _onSelect(_localTarget);
    } else if (closePages) {
      // Closes any server page opened from it as the server went. A page
      // opened from it since is one that shows what this device has
      // (v2.18 Item 6), and stays.
      _contentNavKey.currentState
          ?.popUntil((route) => route.settings.name == '/local');
    }
  }

  void _read(LocalFile file) {
    final issueId = file.issueId;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (issueId != null) {
      navigator.pushNamed('/reader', arguments: issueId);
    } else {
      navigator.pushNamed('/reader/local',
          arguments: LocalReaderArgs(file.location, name: file.fileName));
    }
  }

  Future<void> _addFile() async {
    final message =
        await addDeviceFile(_localFiles, widget.files, widget.localCbz);
    if (message == null || !mounted) return;
    _reloadLocalFiles();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _search() {
    final local = _localSearch.open;
    if (_active.kind == NavKind.local && local != null) {
      local();
    } else {
      unawaited(_searchServer());
    }
  }

  // A result opens its page, an issue's or a series' (v2.18 Items 9 and 10),
  // and going back from that page returns to the results.
  Future<void> _searchServer([SearchPick? back]) async {
    final picked = await showSearch(
        context: context,
        delegate: ComicSearchDelegate(api: widget.api, back: back),
        query: back?.query ?? '');
    final content = _contentNavKey.currentState;
    if (picked == null || content == null || !mounted) return;
    final selections = _selections;
    if (picked.single) {
      await content.pushNamed('/issue', arguments: picked.anchorId);
    } else {
      // Only the issues that match.
      await content.pushNamed('/series',
          arguments: SeriesRoute(picked.anchorId, q: picked.query));
    }
    if (mounted && selections == _selections) await _searchServer(picked);
  }

  // From Local files' banner (v2.18 Item 5), as Settings' Go online does.
  void _goOnline() {
    widget.settings.offline = false;
    widget.api.offline = false;
    _checkAndLoad();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context, rootNavigator: true).pushNamed('/settings');
    _checkAndLoad();
  }

  bool _railCollapsed(BuildContext context) {
    if (_collapsedOverride != null) return _collapsedOverride!;
    return MediaQuery.orientationOf(context) == Orientation.portrait;
  }

  void _onSelect(NavTarget target) {
    _selections++;
    setState(() => _active = target);
    final route = _routeFor(target);
    _contentNavKey.currentState
        ?.pushNamedAndRemoveUntil(route.name, (_) => false, arguments: route.arguments);
  }

  ({String name, Object? arguments}) _routeFor(NavTarget target) {
    switch (target.kind) {
      case NavKind.local:
        return (name: '/local', arguments: null);
      case NavKind.home:
        return (name: '/home', arguments: null);
      case NavKind.all:
        return (name: '/browse', arguments: const BrowseFilter(kind: NavKind.all, label: 'All'));
      case NavKind.singles:
        return (name: '/browse', arguments: const BrowseFilter(kind: NavKind.singles, label: 'Singles'));
      case NavKind.series:
        return (name: '/browse', arguments: const BrowseFilter(kind: NavKind.series, label: 'Series'));
      case NavKind.unread:
        return (name: '/browse', arguments: const BrowseFilter(kind: NavKind.unread, label: 'Unread'));
      case NavKind.reading:
        return (name: '/browse', arguments: const BrowseFilter(kind: NavKind.reading, label: 'Reading'));
      case NavKind.read:
        return (name: '/browse', arguments: const BrowseFilter(kind: NavKind.read, label: 'Read'));
      case NavKind.library:
        final tab = _customTabs.firstWhere((t) => t.id == target.tabId);
        if (tab.viewMode == 'folder') {
          return (
            name: '/folder',
            arguments: FolderFilter(tabId: tab.id, tabName: tab.name),
          );
        }
        return (
          name: '/browse',
          arguments: BrowseFilter(kind: NavKind.library, tabId: tab.id, label: tab.name),
        );
    }
  }

  Route<dynamic>? _onGenerateRoute(RouteSettings routeSettings) {
    switch (routeSettings.name) {
      case '/home':
        return MaterialPageRoute(
          builder: (_) => HomeScreen(
            api: widget.api,
            onBrowseLocal: () => _onSelect(_localTarget),
          ),
        );
      case '/local':
        return MaterialPageRoute(
          // Named, so that pages opened from it can be closed down to it.
          settings: routeSettings,
          builder: (_) => LocalFilesScreen(
            service: _localFiles,
            folders: _folders,
            details: _details,
            online: _online,
            sync: widget.syncService,
            matcher: _matcher,
            detailsAsOf: () => widget.settings.matchCheckedAt,
            refresh: _libraryRefresh,
            onOpenIssue: (id) => _contentNavKey.currentState
                ?.pushNamed('/issue', arguments: id),
            onRead: _read,
            onAddFile: widget.localCbz.canPickFiles ? _addFile : null,
            searchHook: _localSearch,
            onRetry: _checkAndLoad,
            mover: _mover,
            goneOffline: () => widget.settings.offline,
            onGoOnline: _goOnline,
            sortMemory: widget.settings,
            serverSet: () => widget.settings.serverUrl.isNotEmpty,
            onOpenLocalIssue: (file) async {
              await _contentNavKey.currentState
                  ?.pushNamed('/local-issue', arguments: file);
            },
          ),
        );
      case '/browse':
        final filter = routeSettings.arguments as BrowseFilter;
        return MaterialPageRoute(
          builder: (_) => BrowseScreen(
            api: widget.api,
            settings: widget.settings,
            filter: filter,
            viewMode: _viewMode,
            onViewModeChanged: (m) => setState(() => _viewMode = m),
            refreshSignal: _libraryRefresh,
          ),
        );
      case '/folder':
        final filter = routeSettings.arguments as FolderFilter;
        return MaterialPageRoute(
          builder: (_) => FolderScreen(api: widget.api, filter: filter),
        );
      case '/series':
        final argument = routeSettings.arguments;
        final series =
            argument is SeriesRoute ? argument : SeriesRoute(argument as int);
        return MaterialPageRoute(
          builder: (_) => SeriesDetailScreen(
            anchorId: series.anchorId,
            field: series.field,
            value: series.value,
            q: series.q,
            api: widget.api,
            downloads: widget.downloads,
            sync: widget.syncService,
          ),
        );
      case '/issue':
        final issueId = routeSettings.arguments as int;
        return MaterialPageRoute(
          builder: (_) => IssueDetailScreen(
            issueId: issueId,
            api: widget.api,
            downloads: widget.downloads,
            sync: widget.syncService,
            onDevice: _localFiles.copyOf,
            mover: _mover,
            pages: widget.issuePages,
          ),
        );
      case '/local-issue':
        final file = routeSettings.arguments as LocalFile;
        return MaterialPageRoute(
          builder: (_) => LocalIssueScreen(
            file: file,
            onMark: (file, read) async {
              await _localFiles.markRead(file, read: read);
              if (file.progressIssueId != null) {
                unawaited(widget.syncService.syncNow());
              }
              return _localFiles.file(file.location);
            },
            onRead: _read,
          ),
        );
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return OnAppResume(
      onResume: _checkAndLoad,
      child: Scaffold(
        backgroundColor: AppColors.of(context).canvas,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: _online,
                builder: (context, online, _) => AppHeader(
                  collapsed: _railCollapsed(context),
                  homeEnabled: online,
                  searchLabel: _active.kind == NavKind.local
                      ? 'Search Local files'
                      : 'Search All',
                  onToggle: () => setState(
                      () => _collapsedOverride = !_railCollapsed(context)),
                  onHome: () => _onSelect(homeTarget),
                  onSearch: _search,
                  onSettings: _openSettings,
                ),
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: _online,
                      builder: (context, online, _) => NavRail(
                        collapsed: _railCollapsed(context),
                        active: _active,
                        customTabs: _customTabs,
                        online: online,
                        onSelect: _onSelect,
                      ),
                    ),
                    Expanded(
                      // Android's Back reaches Local files, for folder view,
                      // and the pages opened from it.
                      child: NavigatorPopHandler(
                        enabled: _active.kind == NavKind.local,
                        onPopWithResult: (_) =>
                            _contentNavKey.currentState?.maybePop(),
                        child: Navigator(
                          key: _contentNavKey,
                          // Lets BrowseScreen's RouteAware see series/issue
                          // pages popped back to it (the root navigator's
                          // observer can't see these).
                          observers: [contentRouteObserver],
                          initialRoute: _routeFor(_active).name,
                          onGenerateRoute: _onGenerateRoute,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
