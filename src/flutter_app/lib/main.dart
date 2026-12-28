import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:app_links/app_links.dart';
import 'package:path_provider/path_provider.dart';
import 'services/app_version.dart';
import 'services/diagnostic_report.dart';
import 'services/error_log.dart';
import 'services/issue_pages.dart';
import 'services/file_catalogue.dart';
import 'services/match_store.dart';
import 'services/matched_copies.dart';
import 'services/api_service.dart';
import 'services/settings_service.dart';
import 'services/licences.dart';
import 'services/local_cbz_service.dart';
import 'services/download_service.dart';
import 'services/sync_store.dart';
import 'services/sync_service.dart';
import 'services/device_library.dart';
import 'services/welcome_guide.dart';
import 'route_observer.dart';
import 'theme/tokens.dart';
import 'widgets/on_app_resume.dart';
import 'widgets/pick_device_comic.dart';
import 'screens/shell_screen.dart';
import 'screens/reader_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/welcome_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await SettingsService.load();
  await _startErrorLog(settings);
  registerLicences();
  // Pages unpacked from a CBR by a run that was cut short.
  await LocalCbzService.deleteLeftovers();
  await DownloadService.deleteLeftovers(settings);
  runApp(Digib00ageApp(settings: settings, welcomeGuide: WelcomeGuide()));
}

/// The error log (v2.14 Item 10): always on, 1 MB and one older copy, in the
/// app's own files folder. The server's address is kept out of it, and out of
/// the diagnostic report. Flutter's and the platform's error callbacks are
/// watched, not handled: what showed before still shows.
Future<void> _startErrorLog(SettingsService settings) async {
  try {
    final folder = await getApplicationSupportDirectory();
    ErrorLog.start(Directory('${folder.path}${Platform.pathSeparator}logs'),
        hidden: () => ErrorLog.serverParts(settings.serverUrl));
  } catch (_) {
    return; // no log; the app runs as it did
  }
  ErrorLog.info(
      'app',
      'Starting digib00age $appVersion (${Platform.operatingSystem} '
          '${Platform.operatingSystemVersion}, ${kReleaseMode ? 'release' : 'debug'} build)');
  final presentError = FlutterError.onError;
  FlutterError.onError = (details) {
    ErrorLog.error('flutter', details.exceptionAsString(), details.exception, details.stack);
    if (presentError != null) presentError(details);
  };
  final before = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    ErrorLog.error('app', 'An error nothing caught', error, stack);
    return before?.call(error, stack) ?? false;
  };
  Isolate.current.addErrorListener(RawReceivePort((dynamic pair) {
    final list = pair as List<dynamic>;
    ErrorLog.error('app', 'An error in a background task', list.first, null);
  }).sendPort);
}

class Digib00ageApp extends StatefulWidget {
  final SettingsService settings;
  /// The app uses the device database; tests pass their own.
  final DeviceLibrary? library;
  final FileCatalogue? files;
  final MatchStore? matches;
  /// The comic that comes with the app. Only the app itself has one: without
  /// it nothing is listed and Settings has no row for it.
  final WelcomeGuide? welcomeGuide;
  const Digib00ageApp(
      {super.key,
      required this.settings,
      this.library,
      this.files,
      this.matches,
      this.welcomeGuide});

  @override
  State<Digib00ageApp> createState() => _Digib00ageAppState();
}

class _Digib00ageAppState extends State<Digib00ageApp> {
  late final ApiService _api;
  late final LocalCbzService _localCbz;
  late final DownloadService _downloads;
  late final SyncStore _syncStore;
  late final SyncService _syncService;
  late final DeviceLibrary _deviceLibrary;
  late final FileCatalogue _files;
  late final MatchStore _matches;
  late final WelcomeGuide? _guide;
  late final Future<void> _recentMoved;
  late final IssuePageStore? _issuePages;
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final AppLinks _appLinks;

  @override
  void initState() {
    super.initState();
    _api = ApiService(widget.settings.serverUrl,
        offline: widget.settings.offline);
    _localCbz = LocalCbzService();
    _downloads = DownloadService(_api, widget.settings, _localCbz)
      ..forgetMissing();
    _syncStore = SyncStore(widget.settings.prefs);
    final database = SqliteDeviceLibrary();
    _deviceLibrary = widget.library ?? database;
    _files = widget.files ?? database;
    _matches = widget.matches ?? database;
    // Tests that pass their own library keep no pages unless it can.
    _issuePages = switch (widget.library) {
      null => database,
      final IssuePageStore pages => pages,
      _ => null,
    };
    _downloads.pages = _issuePages;
    _syncService = SyncService(_api, _syncStore, widget.settings, _downloads,
        copies: MatchedCopies(
          api: _api,
          settings: widget.settings,
          syncStore: _syncStore,
          downloads: _downloads,
          library: _deviceLibrary,
          files: _files,
          matches: _matches,
        ));
    _guide = widget.welcomeGuide;
    // A move that fails loses nothing, and is tried again next time. The page
    // waits for both, so the guide is there the first time it is shown.
    _recentMoved = moveRecentFiles(widget.settings, _files)
        .catchError((Object _) {})
        .then((_) => _guide?.listOnce(_files, widget.settings, _localCbz));
    _initDeepLinks();
  }

  // The stream gives the link that started the app as well as later ones, so
  // asking for that one separately opens it twice (BUG-069).
  void _initDeepLinks() {
    _appLinks = AppLinks();
    _appLinks.uriLinkStream.listen(_handleLink);
  }

  void _handleLink(Uri uri) {
    // digib00age://read/{issue_id}
    if (uri.scheme == 'digib00age' && uri.host == 'read') {
      final idStr = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
      final id = int.tryParse(idStr ?? '');
      if (id != null) _openComic('/reader', id);
      return;
    }
    // BUG-017: a .cbz opened from outside the app (file manager "Open
    // With", browser download) arrives here as a content:// URI, via the same
    // app_links stream the digib00age:// deep link uses. A file:// one isn't
    // taken (v2.17 Item 9).
    if (uri.scheme == 'content') {
      _openSharedCbz(uri);
    }
  }

  Future<void> _openSharedCbz(Uri uri) async {
    try {
      final file = await _localCbz.resolveSharedUri(uri.toString());
      if (file == null) return;
      final args = await rememberDeviceFile(_files, _localCbz, file);
      _openComic('/reader/local', args);
    } catch (e) {
      ErrorLog.warn('open', "Couldn't open a comic shared from another app", e);
      // Resolution failed (revoked permission, unreadable stream, etc.) —
      // nothing to open; fail silently rather than crash, same as
      // LibraryScreen._openLocalFile() does when the picker returns null.
    }
  }

  /// Opens the welcome guide above whatever is showing, so Back returns to it.
  /// False if the comic couldn't be made ready.
  Future<bool> _openGuide() async {
    try {
      final path = await _guide!.ensureFile();
      await _navigatorKey.currentState?.pushNamed('/reader/local',
          arguments: LocalReaderArgs(path, name: WelcomeGuide.fileName));
      return true;
    } catch (e) {
      ErrorLog.warn('open', "Couldn't open the welcome guide", e);
      return false;
    }
  }

  /// What the diagnostic report counts on this device: counts only.
  Future<ReportCounts> _reportCounts() async {
    final folders = await _files.folders();
    var inFolders = 0;
    for (final folder in folders) {
      inFolders += (await _files.folderFiles(folder.tree)).length;
    }
    final answers = await _matches.fileAnswers();
    return ReportCounts(
      watchedFolders: folders.length,
      comicsOnDevice: inFolders,
      openedOnTheirOwn: (await _files.opened()).length,
      matchedToServer: answers.values.where((a) => a.issueId != null).length,
      downloads: _downloads.list().length,
      waitingToSync: _syncStore.dirtyItems().length,
    );
  }

  static const _readerRoutes = {'/reader', '/reader/local'};

  // A comic opened from outside takes the place of one being read, along with
  // anything asked over it, so Back doesn't lead to the earlier one.
  void _openComic(String route, Object arguments) {
    _navigatorKey.currentState?.pushNamedAndRemoveUntil(
      route,
      (below) =>
          below is! PopupRoute &&
          !_readerRoutes.contains(below.settings.name),
      arguments: arguments,
    );
  }

  @override
  Widget build(BuildContext context) {
    return OnAppResume(
      onResume: _syncService.syncAndRefresh,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: widget.settings.themeModeNotifier,
        builder: (context, themeMode, _) => MaterialApp(
          title: 'digib00age',
          navigatorKey: _navigatorKey,
          navigatorObservers: [routeObserver],
          debugShowCheckedModeBanner: false,
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: themeMode,
          onGenerateInitialRoutes: _buildInitialRoutes,
          onGenerateRoute: _buildRoute,
        ),
      ),
    );
  }

  // Flutter's default initial-route generation (triggered by plain
  // `initialRoute:`) silently also builds and pushes '/' underneath any
  // non-'/' initial route, so WelcomeScreen would always find itself able to
  // pop straight to an already-built ShellScreen even on a genuinely fresh
  // launch. Returning a single explicit route here is what actually makes
  // '/welcome' the one and only route on first launch.
  List<Route<dynamic>> _buildInitialRoutes(String initialRouteName) {
    final name = widget.settings.suppressWelcome ? '/' : '/welcome';
    return [_buildRoute(RouteSettings(name: name))!];
  }

  Route<dynamic>? _buildRoute(RouteSettings routeSettings) {
    switch (routeSettings.name) {
      case '/welcome':
        return MaterialPageRoute(
          builder: (_) => WelcomeScreen(
            settings: widget.settings,
            onOpenGuide: _guide == null ? null : _openGuide,
          ),
        );
      case '/':
        return MaterialPageRoute(
          builder: (_) => ShellScreen(
            startOnLocalFiles: routeSettings.arguments == 'local',
            ready: _recentMoved,
            syncStore: _syncStore,
            library: _deviceLibrary,
            files: _files,
            matches: _matches,
            issuePages: _issuePages,
            api: _api,
            settings: widget.settings,
            localCbz: _localCbz,
            downloads: _downloads,
            syncService: _syncService,
          ),
        );
      case '/reader':
        final reader = readerForIssue(
          routeSettings.arguments as int,
          api: _api,
          settings: widget.settings,
          localCbz: _localCbz,
          downloads: _downloads,
          syncStore: _syncStore,
          sync: _syncService,
        );
        return MaterialPageRoute(
            settings: routeSettings, builder: (_) => reader);
      case '/reader/local':
        final args = routeSettings.arguments as LocalReaderArgs;
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => LocalReaderScreen(
            filePath: args.filePath,
            settings: widget.settings,
            localCbz: _localCbz,
            issueId: args.issueId,
            name: args.name,
            oldPath: args.oldPath,
            // A file that isn't a download may be a matched one.
            syncStore: _syncStore,
            downloads: _downloads,
            syncService: _syncService,
            library: args.issueId == null ? _deviceLibrary : null,
            files: args.issueId == null ? _files : null,
          ),
        );
      case '/settings':
        return MaterialPageRoute(
          builder: (_) => SettingsScreen(
            settings: widget.settings,
            api: _api,
            onOpenGuide: _guide == null ? null : _openGuide,
            reportCounts: _reportCounts,
          ),
        );
      default:
        return null;
    }
  }
}
