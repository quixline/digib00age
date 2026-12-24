// Local files (v2.8 Items 2, 3 and 6): the comics on this device, shown the same
// way whether or not the server can be reached.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../route_observer.dart';
import '../services/device_location.dart';
import '../services/download_mover.dart';
import '../services/file_details.dart';
import '../services/folder_service.dart';
import '../services/issue_check.dart';
import '../services/local_files.dart';
import '../services/match_service.dart';
import '../services/sorting.dart';
import '../services/sync_service.dart';
import '../theme/tokens.dart';
import '../widgets/app_header.dart' show SearchHook;
import '../widgets/card_face.dart';
import '../widgets/folder_tile.dart';
import '../widgets/local_file_card.dart';
import '../widgets/local_file_panel.dart';
import '../widgets/local_search_delegate.dart';
import '../widgets/manage_folders_dialog.dart';
import '../widgets/move_to_folder.dart';
import '../widgets/on_app_resume.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/sort_bar.dart';
import '../widgets/status_badge.dart';
import '../widgets/view_toggle_button.dart';
import '../services/error_log.dart';

enum _View { grid, list, folders }

const _bodyPadding = EdgeInsets.fromLTRB(20, 0, 20, 40);

class LocalFilesScreen extends StatefulWidget {
  const LocalFilesScreen({
    super.key,
    required this.service,
    required this.folders,
    required this.details,
    required this.online,
    required this.sync,
    required this.matcher,
    required this.detailsAsOf,
    required this.refresh,
    required this.onOpenIssue,
    required this.onRead,
    this.onAddFile,
    this.searchHook,
    required this.onRetry,
    this.mover,
    this.goneOffline,
    this.onGoOnline,
    this.onOpenLocalIssue,
    this.sortMemory,
    this.serverSet,
  });

  final LocalFilesService service;
  final FolderService folders;
  final FileDetailsReader details;

  /// Whether the server can be reached.
  final ValueListenable<bool> online;
  final SyncService sync;
  final MatchService matcher;

  /// When the server last answered about these files, if it has.
  final DateTime? Function() detailsAsOf;

  /// Changes when the list may be out of date.
  final Listenable refresh;

  /// Opens the server's issue page.
  final ValueChanged<int> onOpenIssue;

  /// Opens the issue page of a comic the server doesn't have, until it is
  /// closed (v2.18 Item 6).
  final Future<void> Function(LocalFile file)? onOpenLocalIssue;
  final ValueChanged<LocalFile> onRead;

  /// Null where the platform can't pick a file.
  final VoidCallback? onAddFile;

  /// The header's search comes here while this page is showing.
  final SearchHook? searchHook;

  /// Asks for the server again.
  final VoidCallback onRetry;

  /// Moves a download into a folder.
  final DownloadMover? mover;

  /// Whether the app has gone offline from Settings (v2.18 Item 5), and how
  /// to go back online from here.
  final bool Function()? goneOffline;
  final VoidCallback? onGoOnline;

  /// Where the sort bar is kept between runs (v2.18 Item 7); none keeps it
  /// while the page is open.
  final SortMemory? sortMemory;

  /// Whether a server is set, so Favourites has anything to keep.
  final bool Function()? serverSet;

  @override
  State<LocalFilesScreen> createState() => _LocalFilesScreenState();
}

class _LocalFilesScreenState extends State<LocalFilesScreen> with RouteAware {
  List<LocalFile>? _files;
  List<FolderState> _folderStates = const [];
  LocalFilter _filter = LocalFilter.all;
  late SortSetting _sort = SortSetting.fromJsonText(
      widget.sortMemory?.sortFor(_sortScreen),
      localSorts,
      SortSetting.localStart);
  static const _sortScreen = 'local';

  bool get _favouritesShown => widget.serverSet?.call() ?? false;

  // The filter pill, then the sort bar's filters and order.
  List<LocalFile> _arrange(List<LocalFile> files) => organiseLocalFiles(
      filterFiles(files, _filter),
      _favouritesShown ? _sort : _sort.copyWith(favourites: false));

  void _setSort(SortSetting next) {
    widget.sortMemory?.keepSort(_sortScreen, next.toJsonText());
    setState(() => _sort = next);
  }
  _View _view = _View.grid;
  // Where folder view is: an added folder's link or appFolder, and the folders
  // below it. No folder is the top.
  String? _folder;
  String _path = '';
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
    widget.searchHook?.open = _search;
    // What is saved shows at once; the folders are listed behind it.
    _reload();
    unawaited(_rescan());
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
    if (widget.searchHook?.open == _search) widget.searchHook!.open = null;
    super.dispose();
  }

  // Lists the added folders again, then shows what that found.
  Future<void> _rescan() async {
    await widget.folders.scan();
    if (mounted) await _reload();
  }

  // Pulled down: the folders again, then the server about everything.
  Future<void> _pulled() async {
    await _rescan();
    if (!mounted || !widget.online.value) return;
    if (await widget.matcher.checkAll() && mounted) await _reload();
    await _send();
  }

  // Asks about files that have no answer yet. Reloading brings us back here,
  // where there is then nothing new to be told.
  Future<void> _checkNew() async {
    if (!mounted || !widget.online.value) return;
    if (await widget.matcher.checkNew() && mounted) {
      await _reload();
      unawaited(_send());
    }
  }

  // Sends what a check queued, and shows that it has gone.
  Future<void> _send() async {
    if (!mounted) return;
    if ((await widget.sync.syncNow()).hadWork && mounted) await _reload();
  }

  Future<void> _reload() async {
    final load = ++_load;
    final files = await widget.service.list();
    final folders = await _readFolders();
    if (!mounted || load != _load) return;
    setState(() {
      _files = files;
      _folderStates = folders;
      // What was open may have gone.
      if (!_stillThere(files)) {
        _folder = null;
        _path = '';
      }
    });
    // Not waited for: the list is already up.
    unawaited(_readDetails(files, load));
  }

  Future<List<FolderState>> _readFolders() async {
    try {
      return await widget.folders.states();
    } catch (_) {
      return const [];
    }
  }

  bool _stillThere(List<LocalFile> files) {
    final folder = _folder;
    if (folder == null) return true;
    // With nothing listed the page says so, and there is nowhere to be.
    if (files.isEmpty) return false;
    if (folder == appFolder) return files.any((f) => f.isDownload);
    if (!_folderStates
        .any((s) => s.folder.tree == folder && s.reachable)) {
      return false;
    }
    return _path.isEmpty ||
        files.any((f) =>
            f.folder == folder &&
            (f.path == _path || f.path.startsWith('$_path/')));
  }

  void _openFolder(FolderEntryTile tile) => setState(() {
        _folder = tile.folder;
        _path = tile.path;
      });

  // Up one folder.
  void _back() => setState(() {
        if (_path.isEmpty) {
          _folder = null;
        } else {
          final cut = _path.lastIndexOf('/');
          _path = cut < 0 ? '' : _path.substring(0, cut);
        }
      });

  // "Download/Comics / Zines"
  String get _crumb {
    final folder = _folder;
    if (folder == null) return 'Folders on this tablet';
    if (folder == appFolder) return 'Downloaded in app';
    final name = _folderStates
        .where((s) => s.folder.tree == folder)
        .map((s) => folderLabel(s.folder.tree, s.folder.name))
        .firstOrNull;
    return [?name, if (_path.isNotEmpty) ..._path.split('/')].join(' / ');
  }

  // One file at a time. Each card is brought up to date as its details arrive.
  Future<void> _readDetails(List<LocalFile> files, int load) async {
    var reordered = false;
    for (final file in files) {
      // A CBR is tried until it has been read; nothing else unsupported is.
      if (!file.supported && !file.isCbr) continue;
      final details = await widget.details.read(file.location,
          stamp: file.stamp,
          // Only a folder's listing gives a size without opening the file.
          size: file.folder == null ? null : file.sizeBytes);
      if (!mounted || load != _load) return;
      if (details == null) {
        // Tried and refused: say why, in place of "Checking…" (v2.9 Item 5).
        final reason = widget.details.unreadableReason(file.location);
        if (file.supported || reason == null || reason == file.unreadable) {
          continue;
        }
        widget.service.noteUnreadable(file.location, reason);
      } else {
        widget.service.noteUnreadable(file.location, null);
        if (details.coverPath == file.coverPath &&
            details.fingerprint == file.fingerprint &&
            details.sizeBytes == file.sizeBytes) {
          continue;
        }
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
      if (!mounted || load != _load) return;
      setState(() => _files = sorted);
    }
    // Their fingerprints are known now, so the server can be asked.
    await _checkNew();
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
    final issueId = file.progressIssueId;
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
    final action = await showLocalFilePanel(context, file,
        online: widget.online.value,
        asOf: widget.detailsAsOf(),
        canMove: widget.mover?.supported ?? false);
    if (action == null || !mounted) return;
    try {
      switch (action) {
        case LocalFileAction.read:
          widget.onRead(file);
          return;
        case LocalFileAction.issuePage:
          // A download or a matched file has the server's page, which shows
          // what was kept when the server can't be reached.
          final issueId = file.issueId ??
              (file.status == LocalStatus.serverAndDevice
                  ? file.server?.issueId
                  : null);
          if (issueId != null) {
            widget.onOpenIssue(issueId);
            return;
          }
          await widget.onOpenLocalIssue?.call(file);
        case LocalFileAction.markRead:
        case LocalFileAction.markUnread:
          await widget.service
              .markRead(file, read: action == LocalFileAction.markRead);
          if (file.progressIssueId != null) unawaited(widget.sync.syncNow());
        case LocalFileAction.moveToFolder:
          if (await moveToFolder(context, widget.mover!, file.issueId!) ==
              MoveOutcome.moved) {
            unawaited(_send());
          }
        case LocalFileAction.deleteDownload:
          if (!await _confirmDelete()) return;
          await widget.service.deleteDownload(file);
        case LocalFileAction.remove:
          await widget.service.removeFromList(file);
      }
    } catch (e) {
      ErrorLog.warn('library', "A change to a comic on this device couldn't be saved", e);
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
    } catch (e) {
      ErrorLog.warn('folders', "A folder couldn't be added", e);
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
    final shown = files == null ? null : _arrange(files);
    // Files may have been added or removed while the app was away. Android's
    // Back goes up a folder; at the top it does what it always did.
    return OnAppResume(
      onResume: _rescan,
      child: PopScope(
        canPop: _view != _View.folders || _folder == null,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: Stack(
          children: [
            const Positioned.fill(child: PageBackdrop()),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: widget.online,
                  builder: (_, online, _) => online
                      ? const SizedBox.shrink()
                      : (widget.goneOffline?.call() ?? false)
                          ? _OfflineBanner(
                              asOf: widget.detailsAsOf(),
                              goneOffline: true,
                              onRetry: widget.onGoOnline ?? widget.onRetry)
                          : _OfflineBanner(
                              asOf: widget.detailsAsOf(),
                              onRetry: widget.onRetry),
                ),
                _header(context, shown?.length,
                    showSort: files != null && files.isNotEmpty,
                    options: files == null
                        ? const SortOptions()
                        : localSortOptions(files)),
                Expanded(
                  child: shown == null
                      ? const Center(child: CircularProgressIndicator())
                      : RefreshIndicator(
                          onRefresh: _pulled, child: _body(files!, shown)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, int? count,
      {bool showSort = false, SortOptions options = const SortOptions()}) {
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
                  if (widget.onAddFile case final addFile?)
                    _HeaderButton('Add file', addFile),
                  ViewToggleButton(
                    icon: Icons.grid_view,
                    tooltip: 'Grid view',
                    active: _view == _View.grid,
                    onTap: () => setState(() => _view = _View.grid),
                  ),
                  ViewToggleButton(
                    icon: Icons.view_list,
                    tooltip: 'List view',
                    active: _view == _View.list,
                    onTap: () => setState(() => _view = _View.list),
                  ),
                  if (widget.folders.supported)
                    ViewToggleButton(
                      icon: Icons.folder_outlined,
                      tooltip: 'Folder view',
                      active: _view == _View.folders,
                      onTap: () => setState(() => _view = _View.folders),
                    ),
                ],
              ),
            ],
          ),
          if (showSort) ...[
            const SizedBox(height: 12),
            SortBar(
              value: _sort,
              sorts: localSorts,
              options: options,
              showFavourites: _favouritesShown,
              newSortTurns: true,
              onChanged: _setSort,
            ),
          ],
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
        onAddFile: widget.onAddFile,
        canAddFolder: widget.folders.supported,
        onAddFolder: _adding ? null : _addFolder,
      ));
    }
    if (_view == _View.folders) return _folderBody(all);
    if (shown.isEmpty) return _message(_nothingShown());
    if (_view == _View.list) {
      return ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: _bodyPadding,
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, i) =>
            LocalFileRow(file: shown[i], onTap: () => _tapped(shown[i])),
      );
    }
    return _grid(shown.length, (i) => _card(shown[i]));
  }

  // The crumb, then the folders here and the files the filter keeps.
  Widget _folderBody(List<LocalFile> all) {
    final colors = AppColors.of(context);
    final level =
        folderLevel(all, _folderStates, folder: _folder, path: _path);
    final folders = level.folders;
    final files = _arrange(level.files);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(_crumb,
                    key: const Key('crumb'),
                    style: AppText.of(context).label()),
              ),
              if (_folder != null)
                FilledButton(
                  onPressed: _back,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.accent,
                    foregroundColor: colors.onAccent,
                    minimumSize: const Size(0, 36),
                  ),
                  child: const Text('← Back'),
                ),
            ],
          ),
        ),
        Expanded(
          child: folders.isEmpty && files.isEmpty
              ? _message(_nothingShown())
              : _grid(
                  folders.length + files.length,
                  (i) => i < folders.length
                      ? FolderTile(
                          tile: folders[i],
                          onTap: () => _openFolder(folders[i]))
                      : _card(files[i - folders.length]),
                  // Each folder keeps its own place in the list.
                  key: PageStorageKey('folder $_folder/$_path'),
                ),
        ),
      ],
    );
  }

  Widget _card(LocalFile file) =>
      LocalFileCard(file: file, onTap: () => _tapped(file));

  Widget _nothingShown() => Text(
        _filter == LocalFilter.notChecked
            ? 'Nothing waiting. Every file has been checked.'
            : 'No files match this filter.',
        style: AppText.of(context).secondary(),
      );

  Widget _grid(int count, Widget Function(int) item, {Key? key}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GridView.builder(
          key: key,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: _bodyPadding,
          // As many to a row as the library's grids have, with a height that
          // holds the words whatever the text size.
          gridDelegate: cardGridDelegate(
              constraints.maxWidth - _bodyPadding.horizontal,
              (width) => LocalFileCard.heightFor(context, width)),
          itemCount: count,
          itemBuilder: (_, i) => item(i),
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
  const _OfflineBanner(
      {this.asOf, this.goneOffline = false, required this.onRetry});

  /// How old the server details shown are, if there are any.
  final DateTime? asOf;

  /// Gone offline from Settings, rather than the server not answering: the
  /// button goes back online.
  final bool goneOffline;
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
              child: Text(
                  [
                    goneOffline
                        ? 'You have gone offline. Showing files on this tablet.'
                        : 'Server offline. Showing files on this tablet.',
                    if (asOf case final at?)
                      'Server details are as of ${asOfWords(at)}.',
                  ].join(' '),
                  style: text.label(size: 13, color: Colors.white)),
            ),
            OutlinedButton(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white),
              ),
              child: Text(goneOffline ? 'Go online' : 'Retry'),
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
    required this.onAddFile,
    required this.canAddFolder,
    required this.onAddFolder,
  });

  final VoidCallback? onAddFile;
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
                : 'Add a comic from this tablet, or download one from your '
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
              if (onAddFile != null)
                canAddFolder
                    ? OutlinedButton(
                        onPressed: onAddFile,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.textPrimary,
                          side: BorderSide(color: colors.borderStrong),
                          minimumSize: const Size(0, 44),
                        ),
                        child: const Text('Add file'),
                      )
                    : FilledButton(
                        onPressed: onAddFile,
                        style: filled,
                        child: const Text('Add file'),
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
