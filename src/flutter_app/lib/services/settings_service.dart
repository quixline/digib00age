import '../models/custom_tab.dart';
import 'sorting.dart' show SortMemory;
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart' show ThemeMode, ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

/// A device file opened lately.
class RecentFile {
  const RecentFile(this.location, {this.name});

  /// A content link, or a path.
  final String location;
  /// Missing for an entry saved as a path, before files were read in place.
  final String? name;
}

class SettingsService implements SortMemory {
  static const _keyServerUrl = 'server_url';
  static const _keyReadingMode = 'reading_mode';
  static const _keyConnectionMode = 'connection_mode';
  static const _keyThemeMode = 'theme_mode';
  static const _keyItemsPerPage = 'items_per_page';
  static const _keySuppressWelcome = 'suppress_welcome';
  static const _keyWelcomeGuideListed = 'welcome_guide_listed';
  static const _keyOffline = 'go_offline';

  static const _validItemsPerPage = {25, 50, 75, 100};

  final SharedPreferences _prefs;
  late final ValueNotifier<ThemeMode> themeModeNotifier;
  late final ValueNotifier<int> itemsPerPageNotifier;

  SettingsService._(this._prefs) {
    themeModeNotifier = ValueNotifier(_readThemeMode());
    itemsPerPageNotifier = ValueNotifier(_readItemsPerPage());
  }

  // Exposed so sibling services (DownloadService, SyncStore, SyncService)
  // can share the same storage instead of each opening their own.
  SharedPreferences get prefs => _prefs;

  static Future<SettingsService> load() async {
    final prefs = await SharedPreferences.getInstance();
    return SettingsService._(prefs);
  }

  ThemeMode _readThemeMode() {
    switch (_prefs.getString(_keyThemeMode)) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  // "auto" (follows OS) / "light" / "dark" — mirrors the web app's Admin
  // Appearance setting (frontend/js/admin.js initTheme()).
  ThemeMode get themeMode => themeModeNotifier.value;
  set themeMode(ThemeMode mode) {
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'auto',
    };
    _prefs.setString(_keyThemeMode, raw);
    themeModeNotifier.value = mode;
  }

  /// The server's address, or empty if none has been set: then the app talks
  /// to no server at all (v2.17 Item 6). There is no default address.
  String get serverUrl {
    final raw = _prefs.getString(_keyServerUrl);
    if (raw == null || !namesAServer(raw)) return '';
    return tidyServerUrl(raw);
  }

  set serverUrl(String v) => _prefs.setString(_keyServerUrl, tidyServerUrl(v));

  /// Go offline (v2.18 Item 5): kept, across restarts, until Go online is
  /// pressed. While it's on the app talks to no server.
  bool get offline => _prefs.getBool(_keyOffline) ?? false;
  set offline(bool v) => _prefs.setBool(_keyOffline, v);

  // Each screen's sort bar (v2.18 Item 7), kept until changed.
  @override
  String? sortFor(String screen) => _prefs.getString('sort_$screen');
  @override
  void keepSort(String screen, String saved) =>
      _prefs.setString('sort_$screen', saved);

  /// A typed server address as it is used: with "http://" unless it names a
  /// scheme, which is put in small letters, and no trailing slash.
  static String tidyServerUrl(String url) {
    final typed = url.trim();
    final scheme = _scheme.matchAsPrefix(typed);
    final rest =
        typed.substring(scheme?.end ?? 0).replaceAll(RegExp(r'/+$'), '');
    return '${scheme?[1]?.toLowerCase() ?? 'http'}://$rest';
  }

  static final _scheme = RegExp('(https?)://', caseSensitive: false);

  /// Whether a typed address names a server at all.
  static bool namesAServer(String url) => !tidyServerUrl(url).endsWith('://');

  /// Whether a typed address would be reached over plain http from outside the
  /// home network, so the connection isn't encrypted on the way (v2.17 Item 5).
  /// Only a warning: the address still works. The desktop's rule
  /// (electron_shared/server.ts).
  static bool isUnprotectedServer(String url) {
    if (!namesAServer(url)) return false;
    final uri = Uri.tryParse(tidyServerUrl(url));
    if (uri == null || uri.scheme != 'http' || uri.host.isEmpty) return false;
    // Only numbers and dots, and not yet four whole numbers ("192.168",
    // "10."): an address still being typed, never flagged, so the notice
    // doesn't flash on the way to a home address (BUG-2026-12-23-A). The
    // desktop's rule too.
    if (RegExp(r'^[\d.]+$').hasMatch(uri.host) &&
        !RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(uri.host)) {
      return false;
    }
    return !isHomeHost(uri.host);
  }

  /// Whether [hostname] is this device or somewhere on the home network, where
  /// plain http is the normal way in.
  static bool isHomeHost(String hostname) {
    var host = hostname.toLowerCase();
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.contains(':')) {
      return host == '::1' ||
          RegExp(r'^f[cd][0-9a-f]{2}:').hasMatch(host) ||
          RegExp(r'^fe[89ab][0-9a-f]:').hasMatch(host);
    }
    final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
        .firstMatch(host);
    if (v4 != null) {
      final a = int.parse(v4[1]!), b = int.parse(v4[2]!);
      return a == 127 ||
          a == 10 ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168) ||
          (a == 169 && b == 254);
    }
    // A name with no dot is one only a home network answers to; so are .local,
    // .lan and .home.
    return !host.contains('.') || RegExp(r'\.(local|lan|home)$').hasMatch(host);
  }

  // "scroll" or "page"
  String get readingMode => _prefs.getString(_keyReadingMode) ?? 'scroll';
  set readingMode(String v) => _prefs.setString(_keyReadingMode, v);

  // Titles-per-page for library/custom-library browse pages — mirrors the
  // web app's Admin "Results per page" setting (frontend/js/admin.js
  // initPagination()), but with a phone-appropriate range.
  int _readItemsPerPage() {
    final raw = _prefs.getInt(_keyItemsPerPage) ?? 25;
    return _validItemsPerPage.contains(raw) ? raw : 25;
  }

  int get itemsPerPage => itemsPerPageNotifier.value;
  set itemsPerPage(int v) {
    final safe = _validItemsPerPage.contains(v) ? v : 25;
    _prefs.setInt(_keyItemsPerPage, safe);
    itemsPerPageNotifier.value = safe;
  }

  // "auto", "server", "local"
  String get connectionMode => _prefs.getString(_keyConnectionMode) ?? 'auto';
  set connectionMode(String v) => _prefs.setString(_keyConnectionMode, v);

  // Whether the Welcome screen (WelcomeScreen, route '/welcome') should be
  // skipped on launch — false by default, so it keeps appearing on cold
  // starts until the user explicitly ticks "Don't show this again".
  bool get suppressWelcome => _prefs.getBool(_keySuppressWelcome) ?? false;
  set suppressWelcome(bool v) => _prefs.setBool(_keySuppressWelcome, v);

  // Whether the welcome guide has been put on the Local files page. Done once,
  // ever: a guide the user removed stays removed.
  bool get welcomeGuideListed => _prefs.getBool(_keyWelcomeGuideListed) ?? false;
  set welcomeGuideListed(bool v) => _prefs.setBool(_keyWelcomeGuideListed, v);

  // Places saved by file path, before the device library. Only read now, to
  // carry them over.
  String _progressKey(String filePath) => 'local_progress:$filePath';

  ({int currentPage, int totalPages})? getLocalProgress(String filePath) {
    final raw = _prefs.getString(_progressKey(filePath));
    if (raw == null) return null;
    final parts = raw.split('/');
    if (parts.length != 2) return null;
    final page = int.tryParse(parts[0]);
    final total = int.tryParse(parts[1]);
    if (page == null || total == null) return null;
    return (currentPage: page, totalPages: total);
  }

  void removeLocalProgress(String filePath) =>
      _prefs.remove(_progressKey(filePath));

  // The server's libraries as last seen, so the left bar can name them while
  // it can't be reached.
  static const _keySavedTabs = 'saved_libraries';

  List<CustomTabInfo> get savedTabs {
    final raw = _prefs.getString(_keySavedTabs);
    if (raw == null) return const [];
    try {
      return [
        for (final tab in jsonDecode(raw) as List)
          CustomTabInfo.fromJson(tab as Map<String, dynamic>),
      ];
    } catch (_) {
      return const [];
    }
  }

  set savedTabs(List<CustomTabInfo> tabs) => _prefs.setString(
      _keySavedTabs, jsonEncode([for (final t in tabs) t.toJson()]));

  // The server the saved answers about device files came from, and when it last
  // answered (v2.8 Item 4).
  static const _keyMatchServer = 'match_server';
  static const _keyMatchCheckedAt = 'match_checked_at';

  String? get matchServer => _prefs.getString(_keyMatchServer);

  set matchServer(String? url) => url == null
      ? _prefs.remove(_keyMatchServer)
      : _prefs.setString(_keyMatchServer, url);

  DateTime? get matchCheckedAt =>
      DateTime.tryParse(_prefs.getString(_keyMatchCheckedAt) ?? '');

  set matchCheckedAt(DateTime? at) => at == null
      ? _prefs.remove(_keyMatchCheckedAt)
      : _prefs.setString(_keyMatchCheckedAt, at.toIso8601String());

  // Recently opened device files, newest first, as once kept. Only read now, to
  // move them into the device database (moveRecentFiles). An entry with a name
  // was saved as JSON; one without is the path itself.
  static const _keyRecentFiles = 'recent_local_files';

  List<RecentFile> get recentFiles => [
        for (final entry in _prefs.getStringList(_keyRecentFiles) ?? <String>[])
          _recentFrom(entry),
      ];

  static RecentFile _recentFrom(String entry) {
    if (!entry.startsWith('{')) return RecentFile(entry);
    final json = jsonDecode(entry) as Map<String, dynamic>;
    return RecentFile(json['location'] as String, name: json['name'] as String?);
  }

  void clearRecentFiles() => _prefs.remove(_keyRecentFiles);
}
