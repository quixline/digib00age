// Local files (v2.8 Items 2 and 3): the comics on this device, shown the same
// way whether or not the server can be reached.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../route_observer.dart';
import '../services/file_details.dart';
import '../services/folder_service.dart';
import '../services/issue_check.dart';
import '../services/local_files.dart';
import '../services/sync_service.dart';
import '../theme/tokens.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/local_file_card.dart';
import '../widgets/local_file_panel.dart';
import '../widgets/local_search_delegate.dart';
import '../widgets/manage_folders_dialog.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/status_badge.dart';
import '../widgets/view_toggle_button.dart';
import 'browse_screen.dart' show ViewMode;

class LocalFilesScreen extends StatefulWidget {
  const LocalFilesScreen({
    super.key,
    required this.service,
    required this.folders,
    required this.details,
    required this.online,
    required this.sync,
    required this.refresh,
    required this.onOpenIssue,
    required this.onRead,
    this.onOpenFile,
    required this.onSettingsReturn,
    required this.onRetry,
  });

  final LocalFilesService service;
  final FolderService folders;
  final FileDetailsReader details;

  /// Whether the server can be reached.
  final ValueListenable<bool> online;
  final SyncService sync;

  /// Changes when the list may be out of date.
  final Listenable refresh;

  /// Opens the server's issue page.
  final ValueChanged<int> onOpenIssue;
  final ValueChanged<LocalFile> onRead;

  /// Null where the platform can't pick a file.
  final VoidCallback? onOpenFile;
  final VoidCallback onSettingsReturn;

  /// Asks for the server again.
  final VoidCallback onRetry;

  @override
  State<LocalFilesScreen> createState() => _LocalFilesScreenState();
}

class _LocalFilesScreenState extends State<LocalFilesScreen> with RouteAware {
  List<LocalFile>? _files;
  LocalFilter _filter = LocalFilter.all;
  ViewMode _view = ViewMode.grid;
  // Counts loads, so that an earlier one stops when a later one starts.
  int _load = 0;
  // Whether the server is being asked about a tapped issue.
  bool _asking = false;
  // Whether a folder is being added from the empty page.
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    widget.refresh.addListener(_reload);
    _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) contentRouteObserver.subscribe(this, route);
  }

  // A download may have been removed on an issue page opened from here.
  @override
  void didPopNext() => _reload();

  @override
  void dispose() {
    contentRouteObserver.unsubscribe(this);
    widget.refresh.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final load = ++_load;
    final files = await widget.service.list();
    if (!mounted || load != _load) return;
    setState(() => _files = files);
    // Not waited for: the list is already up.
    unawaited(_readDetails(files, load));
  }

  // One file at a time. Each card is brought up to date as its details arrive.
  Future<void> _readDetails(List<LocalFile> files, int load) async {
    var reordered = false;
    for (final file in files) {
      // Nothing is read from a kind of file the app can't read.
      if (!file.supported) continue;
      final details = await widget.details.read(file.location,
          stamp: file.stamp,
          // Only a folder's listing gives a size without opening the file.
          size: file.folder == null ? null : file.sizeBytes);
      if (!mounted || load != _load) return;
      if (details == null ||
          (details.coverPath == file.coverPath &&
              details.fingerprint == file.fingerprint &&
              details.sizeBytes == file.sizeBytes)) {
        continue;
      }
      final updated = await widget.service.file(file.location);
      if (!mounted || load != _load) return;
      if (updated == null) continue;
      reordered |= updated.lastReadAt != file.lastReadAt;
      setState(() => _files = [
            for (final f in _files!)
              f.location == updated.location ? updated : f,
          ]);
    }
    // A saved place found by fingerprint can change the order. Sorted once, so
    // cards don't move while covers arrive.
    if (reordered) {
      final sorted = await widget.service.list();
      if (mounted && load == _load) setState(() => _files = sorted);
    }
  }

  // The server is given this long to produce an issue before the panel opens.
  static const _issueTimeout = Duration(seconds: 2);

  // Whether the server's page for this issue can be shown, and is of this comic.
  Future<bool> _serverHas(int issueId) async {
    final check = await widget.sync.check(issueId).timeout(_issueTimeout,
        onTimeout: () => const IssueCheck.unreached());
    return check.reached &&
        !check.notOnServer &&
        check.change != IssueChange.differentComic;
  }

  Future<void> _tapped(LocalFile file) async {
    final issueId = file.issueId;
    if (file.status == LocalStatus.serverAndDevice &&
        widget.online.value &&
        issueId != null) {
      if (_asking) return;
      _asking = true;
      final there = await _serverHas(issueId);
      _asking = false;
      if (!mounted) return;
      if (there) {
        widget.onOpenIssue(issueId);
        return;
      }
      // What was learnt may have changed the card.
      final updated = await widget.service.file(file.location);
      if (!mounted) return;
      file = updated ?? file;
    }
    final action = await showLocalFilePanel(context, file);
    if (action == null || !mounted) return;
    try {
      switch (action) {
        case LocalFileAction.read:
          widget.onRead(file);
          return;
        case LocalFileAction.markRead:
        case LocalFileAction.markUnread:
          await widget.service
              .markRead(file, read: action == LocalFileAction.markRead);
          if (file.isDownload) unawaited(widget.sync.syncNow());
        case LocalFileAction.deleteDownload:
          if (!await _confirmDelete()) return;
          await widget.service.deleteDownload(file);
        case LocalFileAction.remove:
          await widget.service.removeFromList(file);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("That couldn't be saved.")));
      }
    }
    if (mounted) await _reload();
  }

  Future<bool> _confirmDelete() async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Remove download?'),
          content: const Text('This deletes the offline copy from this device.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Remove')),
          ],
        ),
      ) ??
      false;

  void _manageFolders() => unawaited(showManageFolders(
      context, widget.folders,
      onChanged: () {
        if (mounted) unawaited(_reload());
      }));

  // From the empty page; Manage folders says its own.
  Future<void> _addFolder() async {
    setState(() => _adding = true);
    String? message;
    try {
      if (await widget.folders.add() == AddResult.alreadyIncluded) {
        message = folderAlreadyIncluded;
      }
    } catch (_) {
      message = "That couldn't be saved.";
    }
    if (!mounted) return;
    setState(() => _adding = false);
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
    await _reload();
  }

  Future<void> _search() async {
    final chosen = await showSearch(
        context: context, delegate: LocalSearchDelegate(_files ?? const []));
    if (chosen != null && mounted) await _tapped(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    final shown = files == null ? null : filterFiles(files, _filter);
    return Stack(
      children: [
        const Positioned.fill(child: PageBackdrop()),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTopBar(
                onSearch: _search, onSettingsReturn: widget.onSettingsReturn),
            ValueListenableBuilder<bool>(
              valueListenable: widget.online,
              builder: (_, online, _) => online
                  ? const SizedBox.shrink()
                  : _OfflineBanner(onRetry: widget.onRetry),
            ),
            _header(context, shown?.length),
            Expanded(
              child: shown == null
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: _reload, child: _body(files!, shown)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _header(BuildContext context, int? count) {
    final text = AppText.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The buttons go under the count where there isn't room beside it.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 12,
            runSpacing: 8,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('LOCAL FILES', style: text.eyebrow()),
                  const SizedBox(height: 2),
                  Text(
                    count == null
                        ? ' '
                        : '$count ${count == 1 ? 'File' : 'Files'}',
                    style: text.countBig(),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (widget.folders.supported)
                    _HeaderButton('Manage folders', _manageFolders),
                  if (widget.onOpenFile case final openFile?)
                    _HeaderButton('Open a file', openFile),
                  ViewToggleButton(
                    icon: Icons.grid_view,
                    tooltip: 'Grid view',
                    active: _view == ViewMode.grid,
                    onTap: () => setState(() => _view = ViewMode.grid),
                  ),
                  ViewToggleButton(
                    icon: Icons.view_list,
                    tooltip: 'List view',
                    active: _view == ViewMode.list,
                    onTap: () => setState(() => _view = ViewMode.list),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final filter in LocalFilter.values)
                _FilterPill(
                  key: ValueKey(filter),
                  filter: filter,
                  chosen: filter == _filter,
                  onTap: () => setState(() => _filter = filter),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _body(List<LocalFile> all, List<LocalFile> shown) {
    if (all.isEmpty) {
      return _message(_EmptyNotice(
        onOpenFile: widget.onOpenFile,
        canAddFolder: widget.folders.supported,
        onAddFolder: _adding ? null : _addFolder,
      ));
    }
    if (shown.isEmpty) {
      return _message(Text(
        _filter == LocalFilter.notChecked
            ? 'Nothing waiting. Every file has been checked.'
            : 'No files match this filter.',
        style: AppText.of(context).secondary(),
      ));
    }
    const padding = EdgeInsets.fromLTRB(20, 0, 20, 40);
    if (_view == ViewMode.list) {
      return ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, i) =>
            LocalFileRow(file: shown[i], onTap: () => _tapped(shown[i])),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // As many to a row as the library's grids have, with a height that
        // holds the words whatever the text size.
        final width = constraints.maxWidth - padding.horizontal;
        final columns = (width / (AppSpacing.cardMin + AppSpacing.cardGap))
            .ceil()
            .clamp(1, 20);
        final cardWidth =
            (width - AppSpacing.cardGap * (columns - 1)) / columns;
        final textHeight = MediaQuery.textScalerOf(context)
            .scale(LocalFileCard.textHeight);
        return GridView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: AppSpacing.cardGap,
            mainAxisSpacing: AppSpacing.cardGap,
            mainAxisExtent:
                (cardWidth - 8) / AppSpacing.coverRatio + textHeight + 14,
          ),
          itemCount: shown.length,
          itemBuilder: (_, i) =>
              LocalFileCard(file: shown[i], onTap: () => _tapped(shown[i])),
        );
      },
    );
  }

  // A message that can still be pulled to refresh.
  Widget _message(Widget child) => LayoutBuilder(
        builder: (_, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minHeight: constraints.maxHeight,
                minWidth: constraints.maxWidth),
            child: Center(
                child: Padding(
                    padding: const EdgeInsets.all(24), child: child)),
          ),
        ),
      );
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = AppText.of(context);
    // Dark enough for white words in either theme.
    return Material(
      color: const Color(0xFF8F3300),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        child: Row(
          children: [
            const Icon(Icons.wifi_off, size: 16, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Server offline. Showing files on this tablet.',
                  style: text.label(size: 13, color: Colors.white)),
            ),
            OutlinedButton(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white),
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.filter,
    required this.chosen,
    required this.onTap,
  });

  final LocalFilter filter;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final status = filter.status;
    return Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        // No fill: the chosen one has an accent outline.
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          // The same size either way, so nothing shifts on choosing.
          padding: EdgeInsets.fromLTRB(
              chosen ? 7 : 8, chosen ? 4 : 5, chosen ? 13 : 14, chosen ? 4 : 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
            border: Border.all(
              color: chosen ? colors.accent : colors.borderStrong,
              width: chosen ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: status == null
                    ? SizedBox(
                        width: 26,
                        height: 24,
                        child: Icon(Icons.grid_view,
                            size: 15, color: colors.textPrimary),
                      )
                    : StatusBadge(status),
              ),
              const SizedBox(width: 8),
              Text(
                filter.label,
                style: AppText.of(context).label(
                  size: 12,
                  color:
                      chosen ? colors.textPrimary : colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.textPrimary,
        side: BorderSide(color: colors.border),
        minimumSize: const Size(0, 40),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd)),
      ),
      child: Text(label),
    );
  }
}

class _EmptyNotice extends StatelessWidget {
  const _EmptyNotice({
    required this.onOpenFile,
    required this.canAddFolder,
    required this.onAddFolder,
  });

  final VoidCallback? onOpenFile;
  final bool canAddFolder;
  /// Null while a folder is being added.
  final VoidCallback? onAddFolder;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final filled = FilledButton.styleFrom(
      backgroundColor: colors.accent,
      foregroundColor: colors.onAccent,
      minimumSize: const Size(0, 44),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
              canAddFolder
                  ? Icons.create_new_folder_outlined
                  : Icons.tablet_android,
              size: 56,
              color: colors.textSecondary),
          const SizedBox(height: 12),
          Text('No files on this tablet yet',
              textAlign: TextAlign.center, style: text.label(size: 22)),
          const SizedBox(height: 8),
          Text(
            canAddFolder
                ? 'Add a folder of comics. digib00age reads them where they '
                    'are, so nothing is copied. Comics you download from your '
                    'server appear here too.'
                : 'Open a comic from this tablet, or download one from your '
                    'server, and it appears here.',
            textAlign: TextAlign.center,
            style: text.secondary(),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              if (canAddFolder)
                FilledButton(
                  onPressed: onAddFolder,
                  style: filled,
                  child: onAddFolder == null
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Add a folder'),
                ),
              if (onOpenFile != null)
                canAddFolder
                    ? OutlinedButton(
                        onPressed: onOpenFile,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.textPrimary,
                          side: BorderSide(color: colors.borderStrong),
                          minimumSize: const Size(0, 44),
                        ),
                        child: const Text('Open a file'),
                      )
                    : FilledButton(
                        onPressed: onOpenFile,
                        style: filled,
                        child: const Text('Open a file'),
                      ),
            ],
          ),
          if (canAddFolder) ...[
            const SizedBox(height: 16),
            Text(
              "Android doesn't allow the whole Download folder to be added. "
              'Choose a folder inside it, such as Download/Comics.',
              textAlign: TextAlign.center,
              style: text.secondary(size: 12),
            ),
          ],
        ],
      ),
    );
  }
}
