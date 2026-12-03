import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../services/settings_service.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsService settings;
  final ApiService api;

  /// Opens the welcome guide comic; false if it couldn't be. The row is left
  /// out without it.
  final Future<bool> Function()? onOpenGuide;

  const SettingsScreen({
    super.key,
    required this.settings,
    required this.api,
    this.onOpenGuide,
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

  void _save() {
    final typed = _urlController.text;
    // An empty address would reach nothing: the one there was stays.
    final named = SettingsService.namesAServer(typed);
    if (named) {
      widget.settings.serverUrl = typed;
      // As saved, not as typed.
      widget.api.baseUrl = widget.settings.serverUrl;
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
          const Divider(height: 32),
          Text(
            'digib00age v1.0',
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
