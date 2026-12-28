import 'dart:io';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../services/app_version.dart';
import '../services/update_notice.dart';
import '../services/diagnostic_report.dart';
import '../services/error_log.dart';
import '../services/settings_service.dart';
import '../services/sync_service.dart';
import '../theme/tokens.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsService settings;
  final ApiService api;

  /// Opens the welcome guide comic; false if it couldn't be. The row is left
  /// out without it.
  final Future<bool> Function()? onOpenGuide;

  /// What the diagnostic report counts on this device. The report leaves the
  /// counts out without it.
  final Future<ReportCounts> Function()? reportCounts;

  const SettingsScreen({
    super.key,
    required this.settings,
    required this.api,
    this.onOpenGuide,
    this.reportCounts,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _urlController;
  String _testResult = '';
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.settings.serverUrl);
    _askForUpdate();
  }

  /// A newer tablet-app version told by our own server (v2.14 Item 13), shown
  /// as a quiet row in About. Not in the Google Play build.
  UpdateTold? _update;

  Future<void> _askForUpdate() async {
    if (kPlayBuild || !SettingsService.namesAServer(widget.settings.serverUrl)) return;
    final told = newerThan(await widget.api.androidUpdate(), appVersion);
    if (mounted) setState(() => _update = told);
  }

  /// Check for updates: with a server, ask it and say what it knows; with none,
  /// the only thing to do is open the download page.
  Future<void> _checkForUpdates() async {
    if (widget.settings.offline &&
        SettingsService.namesAServer(widget.settings.serverUrl)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('You have gone offline. Go online to ask your '
              'server.')));
      return;
    }
    if (!SettingsService.namesAServer(widget.settings.serverUrl)) {
      await _openUrl(releasesPage);
      return;
    }
    final told = newerThan(await widget.api.androidUpdate(), appVersion);
    if (!mounted) return;
    setState(() => _update = told);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(told != null
          ? 'Version ${told.version} is available.'
          : "Your server doesn't know of a newer version. The person who runs it "
              'can check in Admin > Updates.'),
    ));
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _openGuide() async {
    final opened = await widget.onOpenGuide!();
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("The welcome guide couldn't be opened")),
      );
    }
  }

  /// Builds the diagnostic report and puts it on the clipboard (v2.14 Item 10).
  /// Nothing is sent anywhere.
  Future<void> _copyReport() async {
    final media = MediaQuery.of(context);
    final size = media.size;
    final server = widget.settings.serverUrl;
    final answer = await widget.api.pingDetails();
    var counts = const ReportCounts();
    try {
      counts = await widget.reportCounts?.call() ?? counts;
    } catch (e) {
      ErrorLog.warn('report', "Couldn't count the comics on this device", e);
    }
    final text = buildDiagnosticReport(
      version: appVersion,
      system: '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      dart: Platform.version.split(' ').first,
      screen: '${size.width.round()} x ${size.height.round()} dp, '
          'density ${media.devicePixelRatio.toStringAsFixed(2)}',
      theme: widget.settings.themeMode.name,
      readingMode: widget.settings.readingMode,
      titlesPerPage: widget.settings.itemsPerPage,
      serverSet: SettingsService.namesAServer(server),
      offline: widget.settings.offline,
      serverReachable: answer.reachable,
      serverVersion: answer.version,
      counts: counts,
      logLines: ErrorLog.current?.recent() ?? const [],
      now: DateTime.now(),
      hidden: ErrorLog.serverParts(server),
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('The diagnostic report is copied. Paste it into your '
            'message. Nothing was sent anywhere.'),
      ),
    );
  }

  Future<void> _testConnection() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _testing = true;
      _testResult = '';
    });
    // Tested as it would be saved (BUG-070).
    final testApi = ApiService(SettingsService.tidyServerUrl(url));
    final ok = await testApi.checkConnection();
    setState(() {
      _testing = false;
      _testResult = ok ? 'Connected successfully' : 'Could not connect — check URL and server';
    });
  }

  /// Go offline or online (v2.18 Item 5). It takes effect at once, and is
  /// kept until pressed again; back on the library the app checks the server
  /// again, or shows only Local files.
  void _setOffline(bool offline) {
    widget.settings.offline = offline;
    widget.api.offline = offline;
    setState(() {});
  }

  void _save() {
    final typed = _urlController.text;
    // An empty address would reach nothing: the one there was stays.
    final named = SettingsService.namesAServer(typed);
    if (named) {
      final before = widget.settings.serverUrl;
      widget.settings.serverUrl = typed;
      // As saved, not as typed.
      widget.api.baseUrl = widget.settings.serverUrl;
      if (before.isNotEmpty && before != widget.settings.serverUrl) {
        SyncService.forgetStreamed(widget.settings);
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(named
            ? 'Settings saved'
            : "Settings saved. The server address was empty, so it wasn't "
                'changed.'),
      ),
    );
    Navigator.of(context).pop(true); // signal that URL changed
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Server', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _urlController,
            decoration: const InputDecoration(
              labelText: 'digib00age server URL',
              hintText: 'http://192.168.1.10:9800',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
          // Plain http outside the home network (v2.17 Item 5).
          ValueListenableBuilder(
            valueListenable: _urlController,
            builder: (context, typed, _) =>
                SettingsService.isUnprotectedServer(typed.text)
                    ? const UnencryptedNotice()
                    : const SizedBox.shrink(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              ElevatedButton.icon(
                onPressed: _testing ? null : _testConnection,
                icon: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_find),
                label: const Text('Test connection'),
              ),
              // Only for a server already saved: there's nothing else to go
              // offline from.
              if (SettingsService.namesAServer(widget.settings.serverUrl)) ...[
                const SizedBox(width: 12),
                widget.settings.offline
                    ? FilledButton(
                        onPressed: () => _setOffline(false),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.of(context).accent,
                          foregroundColor: AppColors.of(context).onAccent,
                        ),
                        child: const Text('Go online'),
                      )
                    : ElevatedButton(
                        onPressed: () => _setOffline(true),
                        child: const Text('Go offline'),
                      ),
              ],
              const SizedBox(width: 12),
              if (_testResult.isNotEmpty)
                Expanded(
                  child: Text(
                    _testResult,
                    style: TextStyle(
                      color: _testResult.startsWith('Connected')
                          ? Colors.greenAccent
                          : Colors.redAccent,
                      fontSize: 13,
                    ),
                  ),
                ),
            ],
          ),
          if (widget.settings.offline &&
              SettingsService.namesAServer(widget.settings.serverUrl))
            const OfflineNotice(),
          const Divider(height: 32),
          Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _AppearanceTile(settings: widget.settings),
          const Divider(height: 32),
          Text('Reading', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _ReadingModeTile(settings: widget.settings),
          const Divider(height: 32),
          Text('Library', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _ItemsPerPageTile(settings: widget.settings),
          const Divider(height: 32),
          Text('About', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_update != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.system_update_alt,
                  color: Theme.of(context).colorScheme.primary),
              title: Text('Version ${_update!.version} is available'),
              subtitle: Text('You have $appVersion'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => _openUrl(safeReleaseUrl(_update!.url)),
            ),
          if (!kPlayBuild)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.refresh),
              title: const Text('Check for updates'),
              onTap: _checkForUpdates,
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline),
            title: const Text('What is this app?'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).pushNamed('/welcome'),
          ),
          if (widget.onOpenGuide != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('Welcome guide'),
              subtitle: const Text('A five-page comic about using the app'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openGuide,
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.feedback_outlined),
            title: const Text('Report a problem or send feedback'),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _openUrl(reportProblemUrl()),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy Policy'),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _openUrl('https://digib00age.cc/privacy.html'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: const Text('Terms of Service'),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _openUrl('https://digib00age.cc/terms.html'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.article_outlined),
            title: const Text('Open-source licences'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'digib00age',
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Copy diagnostic report'),
            subtitle: const Text('For when something goes wrong: paste it into '
                'a message. Nothing is sent from here'),
            onTap: _copyReport,
          ),
          const Divider(height: 32),
          Text(
            'digib00age v$appVersion',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $url')),
      );
    }
  }
}

class _AppearanceTile extends StatefulWidget {
  final SettingsService settings;
  const _AppearanceTile({required this.settings});

  @override
  State<_AppearanceTile> createState() => _AppearanceTileState();
}

class _AppearanceTileState extends State<_AppearanceTile> {
  late ThemeMode _mode;

  @override
  void initState() {
    super.initState();
    _mode = widget.settings.themeMode;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Theme'),
        const SizedBox(height: 6),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('Auto'), icon: Icon(Icons.brightness_auto)),
            ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
            ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
          ],
          selected: {_mode},
          onSelectionChanged: (v) {
            setState(() => _mode = v.first);
            widget.settings.themeMode = v.first;
          },
        ),
      ],
    );
  }
}

class _ItemsPerPageTile extends StatefulWidget {
  final SettingsService settings;
  const _ItemsPerPageTile({required this.settings});

  @override
  State<_ItemsPerPageTile> createState() => _ItemsPerPageTileState();
}

class _ItemsPerPageTileState extends State<_ItemsPerPageTile> {
  late int _value;

  @override
  void initState() {
    super.initState();
    _value = widget.settings.itemsPerPage;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Titles per page'),
        const SizedBox(height: 6),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 25, label: Text('25')),
            ButtonSegment(value: 50, label: Text('50')),
            ButtonSegment(value: 75, label: Text('75')),
            ButtonSegment(value: 100, label: Text('100')),
          ],
          selected: {_value},
          onSelectionChanged: (v) {
            setState(() => _value = v.first);
            widget.settings.itemsPerPage = v.first;
          },
        ),
      ],
    );
  }
}

class _ReadingModeTile extends StatefulWidget {
  final SettingsService settings;
  const _ReadingModeTile({required this.settings});

  @override
  State<_ReadingModeTile> createState() => _ReadingModeTileState();
}

class _ReadingModeTileState extends State<_ReadingModeTile> {
  late String _mode;

  @override
  void initState() {
    super.initState();
    _mode = widget.settings.readingMode;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Reading mode'),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'scroll', label: Text('Scroll'), icon: Icon(Icons.swap_vert)),
            ButtonSegment(value: 'page', label: Text('Page'), icon: Icon(Icons.chrome_reader_mode)),
          ],
          selected: {_mode},
          onSelectionChanged: (v) {
            setState(() => _mode = v.first);
            widget.settings.readingMode = v.first;
          },
        ),
      ],
    );
  }
}

/// Shown in Settings while the app has gone offline (v2.18 Item 5).
class OfflineNotice extends StatelessWidget {
  const OfflineNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final colours = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: colours.warnTint,
            border: Border.all(color: colours.warnBorder),
            borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          ),
          child: Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: 'Offline. ',
                  style: TextStyle(
                      color: colours.warn, fontWeight: FontWeight.w700)),
              const TextSpan(
                  text: "The app won't contact your server until you press "
                      'Go online, even after it restarts. Comics on this '
                      'device still open, and places you read are sent when '
                      'you go back online.'),
            ]),
            style: text.bodyMedium,
          ),
        ),
      ),
    );
  }
}

/// Said under the server address when it would be reached over plain http from
/// outside the home network: the desktop's notice and words (v2.17 Item 5).
class UnencryptedNotice extends StatelessWidget {
  const UnencryptedNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final colours = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        container: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: colours.warnTint,
            border: Border.all(color: colours.warnBorder),
            borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(Icons.warning_amber_rounded,
                    size: 20, color: colours.warn),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("This connection isn't encrypted",
                        style: text.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(
                      'This address is on the internet and starts with '
                      'http://. On a shared or public network, others could '
                      'see which comics you read and change your reading '
                      'places. If your server has https://, use that instead. '
                      'Otherwise, keep to your home network.',
                      style: text.bodySmall?.copyWith(
                          height: 1.5, color: colours.textSecondary),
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
