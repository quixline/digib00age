import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/issue.dart';
import '../models/local_file.dart';
import '../services/api_service.dart';
import '../services/download_mover.dart';
import '../services/download_service.dart';
import '../services/issue_pages.dart';
import '../services/language_name.dart';
import '../services/sync_service.dart';
import '../services/unreadable_wording.dart';
import '../theme/tokens.dart';
import '../widgets/card_face.dart';
import '../widgets/blurred_backdrop.dart';
import '../widgets/field_link.dart';
import '../widgets/pill_button.dart';
import '../widgets/local_file_card.dart' show LocalCover;
import '../widgets/local_file_panel.dart' show asOfWords, bytesWords;
import 'reader_screen.dart' show LocalReaderArgs;
import '../widgets/move_to_folder.dart';
import '../services/error_log.dart';
import '../services/server_images.dart';

class IssueDetailScreen extends StatefulWidget {
  final int issueId;
  final ApiService api;
  final DownloadService downloads;
  final SyncService sync;

  /// The card of an issue's copy on this device, if it has one.
  final Future<LocalFile?> Function(int issueId)? onDevice;

  /// Moves a download into a folder.
  final DownloadMover? mover;

  /// The server's pages kept for comics on this device, shown when it can't
  /// be reached (v2.18 Item 6).
  final IssuePageStore? pages;

  const IssueDetailScreen({
    super.key,
    required this.issueId,
    required this.api,
    required this.downloads,
    required this.sync,
    this.onDevice,
    this.mover,
    this.pages,
  });

  @override
  State<IssueDetailScreen> createState() => _IssueDetailScreenState();
}

class _IssueDetailScreenState extends State<IssueDetailScreen> {
  Issue? _issue;
  bool _loading = true;
  String? _error;
  // Local optimistic overrides (README: "update state immediately, persist
  // via the API") so a tap doesn't wait on a full reload.
  String? _readStatusOverride;
  bool? _favouriteOverride;
  bool? _queuedOverride;
  int? _ratingOverride;
  bool _downloading = false;
  LocalFile? _copy;
  // Shown from what was kept, because the server couldn't be asked (v2.18
  // Item 6); [_keptAt] is when the server sent it, if that is known.
  bool _offline = false;
  DateTime? _keptAt;

  @override
  void initState() {
    super.initState();
    _load(widget.issueId);
  }

  Future<void> _load(int issueId) async {
    setState(() {
      _loading = true;
      _error = null;
      _readStatusOverride = null;
      _favouriteOverride = null;
      _queuedOverride = null;
      _ratingOverride = null;
      _copy = null;
    });
    try {
      final issue = await widget.api.getIssue(issueId);
      if (mounted) {
        setState(() {
          _issue = issue;
          _offline = false;
          _keptAt = null;
          _loading = false;
        });
      }
      await _loadCopy(issueId);
      _keep(issue);
    } catch (e) {
      if (await _showKept(issueId)) return;
      ErrorLog.warn('server', "Couldn't load issue details", e);
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  // The page last sent for a comic on this device, or what the server said of
  // a matched file. False if there is neither.
  Future<bool> _showKept(int issueId) async {
    Issue? issue;
    DateTime? at;
    try {
      final kept = await widget.pages?.keptIssuePage(issueId);
      if (kept != null) {
        issue = Issue.fromJson(kept.json);
        at = kept.savedAt;
      }
    } catch (e) {
      ErrorLog.warn('library', "Couldn't read a kept issue page", e);
    }
    LocalFile? copy;
    try {
      copy = await widget.onDevice?.call(issueId);
    } catch (_) {}
    if (issue == null) {
      final server = copy?.server;
      if (server == null || server.issueId != issueId) return false;
      issue = Issue.fromServerDetails(server);
    }
    if (!mounted) return true;
    setState(() {
      _issue = issue;
      _copy = copy;
      _offline = true;
      _keptAt = at;
      _loading = false;
    });
    return true;
  }

  // Kept for a comic on this device, to be shown when the server can't be
  // reached. Never fails the page.
  void _keep(Issue issue) {
    final json = issue.json;
    final pages = widget.pages;
    if (json == null || pages == null || !mounted || _issue?.id != issue.id) {
      return;
    }
    if (_copy == null && widget.downloads.findByIssueId(issue.id) == null) {
      return;
    }
    pages.keepIssuePage(issue.id, json).catchError((Object e) {
      ErrorLog.warn('library', "Couldn't keep an issue page", e);
    });
  }

  // Offline, a matched file is read from this device; anything else from
  // where the reader finds it.
  void _openReader(Issue issue) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final copy = _copy;
    if (_offline &&
        copy != null &&
        widget.downloads.findByIssueId(issue.id) == null) {
      navigator.pushNamed('/reader/local',
          arguments: LocalReaderArgs(copy.location, name: copy.fileName));
    } else {
      navigator.pushNamed('/reader', arguments: issue.id);
    }
  }

  // The page stands without it.
  Future<void> _loadCopy(int issueId) async {
    LocalFile? copy;
    try {
      copy = await widget.onDevice?.call(issueId);
    } catch (_) {}
    // Another issue may be showing by now.
    if (mounted && _issue?.id == issueId) setState(() => _copy = copy);
  }

  void _toggleRead() {
    final issue = _issue!;
    final isRead = (_readStatusOverride ?? issue.readStatus) == 'read';
    final next = isRead ? 'unread' : 'read';
    setState(() => _readStatusOverride = next);
    widget.sync.mark(issue.id, read: next == 'read');
  }

  void _toggleFavourite() {
    final issue = _issue!;
    final isFav = _favouriteOverride ?? issue.favorites;
    setState(() => _favouriteOverride = !isFav);
    widget.api.toggleFavorite(issue.id, !isFav);
  }

  // The reading queue, as on the web (v2.18 Item 3).
  void _toggleQueued() {
    final issue = _issue!;
    final queued = _queuedOverride ?? issue.queued;
    setState(() => _queuedOverride = !queued);
    widget.api.setQueued(issue.id, !queued).catchError((Object e) {
      ErrorLog.warn('server', "Couldn't change the reading queue", e);
      if (mounted && _issue?.id == issue.id) {
        setState(() => _queuedOverride = queued);
      }
    });
  }

  void _setRating(int star) {
    final issue = _issue!;
    final current = _ratingOverride ?? issue.personalRating ?? 0;
    final next = current == star ? 0 : star;
    setState(() => _ratingOverride = next);
    widget.api.setRating(issue.id, next);
  }

  Future<void> _download() async {
    final issue = _issue!;
    setState(() => _downloading = true);
    try {
      await widget.downloads.download(
        issue.id,
        series: issue.series,
        number: issue.number,
        title: issue.title,
      );
      await _loadCopy(issue.id);
      _keep(issue);
    } catch (e) {
      ErrorLog.warn('download', "Couldn't download an issue", e);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(downloadFailure(e))));
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  // The box then shows the file the download has become.
  Future<void> _move() async {
    final id = _issue!.id;
    final outcome = await moveToFolder(context, widget.mover!, id);
    if (outcome != MoveOutcome.moved) return;
    unawaited(widget.sync.syncNow());
    if (!mounted || _issue?.id != id) return;
    setState(() => _copy = null);
    await _loadCopy(id);
  }

  Future<void> _confirmRemoveDownload() async {
    final id = _issue!.id;
    // Pop with the dialog's own context: the dialog sits on the root
    // navigator, this screen on ShellScreen's nested one.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete download?'),
        content: const Text('This deletes the offline copy from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.downloads.delete(id);
      if (!mounted) return;
      setState(() => _copy = null);
      // A matched file of the issue may still be here.
      await _loadCopy(id);
    }
  }

  // What pressing the format does, as on the web: a series of several issues
  // opens the series, any other format lists what has it.
  VoidCallback? _formatAction(Issue issue) {
    final format = issue.format?.trim() ?? '';
    if (format.isEmpty) return null;
    if (format == 'Series' && (issue.count ?? 0) > 1) {
      return () =>
          Navigator.of(context).pushNamed('/series', arguments: issue.id);
    }
    return () => openField(context, 'format', format);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)));
    }

    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final issue = _issue!;
    final offline = _offline;
    // Offline, this device's own place is the newest known.
    final copy = _copy;
    final readStatus = _readStatusOverride ??
        (offline && copy != null ? copy.readState : issue.readStatus);
    final currentPage =
        offline && copy != null ? copy.currentPage : issue.currentPage;
    final favourite = _favouriteOverride ?? issue.favorites;
    final queued = _queuedOverride ?? issue.queued;
    final rating = _ratingOverride ?? issue.personalRating ?? 0;
    final downloaded = widget.downloads.findByIssueId(issue.id) != null;
    final matched = !downloaded && _copy?.isDownload == false;
    final orientation = MediaQuery.orientationOf(context);
    final coverColumnWidth = orientation == Orientation.portrait ? 190.0 : 210.0;
    final coverUrl = '${widget.api.baseUrl}${issue.coverPath}';
    final isSeriesIssue = issue.formatGroup != 'Singles';
    final hasNumber = isSeriesIssue && issue.number != null && issue.number!.isNotEmpty;
    final formatLabel = (issue.format != null && issue.format!.trim().isNotEmpty)
        ? issue.format!
        : (isSeriesIssue ? 'Series' : 'Single');

    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 440,
          child: BlurredBackdrop(imageUrl: coverUrl, issue: true),
        ),
        Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PillButton(label: '← Back', onTap: () => Navigator.of(context).pop()),
                    ),
                    if (offline) ...[
                      const SizedBox(height: 10),
                      Text(
                        _keptAt == null
                            ? "Offline. What your server last said about this comic."
                            : "Offline. Your server's details as of ${asOfWords(_keptAt!)}.",
                        style: text.meta(size: 13, color: colors.warn),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: coverColumnWidth,
                          child: Column(
                            children: [
                              GestureDetector(
                                onTap: () => _openReader(issue),
                                child: AspectRatio(
                                  aspectRatio: AppSpacing.coverRatio,
                                  child: Container(
                                    clipBehavior: Clip.antiAlias,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                                      border: Border.all(color: colors.border),
                                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 60, offset: Offset(0, 20))],
                                    ),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        CachedNetworkImage(
                                          imageUrl: coverUrl,
                                          cacheManager: serverCoverCache,
                                          fit: BoxFit.cover,
                                          errorWidget: (_, _, _) => copy?.coverPath != null
                                              ? LocalCover(copy!.coverPath)
                                              : Container(color: colors.surfaceRaised),
                                        ),
                                        ...coverMarks(
                                            favourite: favourite,
                                            flagged: issue.flagged,
                                            percent: barPercent(
                                                readStatus,
                                                (issue.pageCount ?? 0) > 0
                                                    ? (currentPage * 100 / issue.pageCount!).round()
                                                    : 0)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              _PrimaryButton(
                                label: readStatus == 'read' ? 'Read Again' : (readStatus == 'reading' ? 'Continue Reading' : 'Start Reading'),
                                onTap: () => _openReader(issue),
                              ),
                              const SizedBox(height: 8),
                              _SecondaryButton(
                                label: readStatus == 'read' ? '✓ Read' : 'Mark as Read',
                                onTap: _toggleRead,
                              ),
                              const SizedBox(height: 8),
                              _SecondaryButton(
                                label: favourite ? '★ In Favourites' : '★ Add to Favourites',
                                gold: favourite,
                                // Favourites, the queue and ratings are the
                                // server's, so wait for it.
                                onTap: offline ? null : _toggleFavourite,
                              ),
                              const SizedBox(height: 8),
                              _SecondaryButton(
                                label: queued ? 'Queued' : 'Add to Reading Queue',
                                icon: Icons.menu_book_outlined,
                                accent: queued,
                                onTap: offline ? null : _toggleQueued,
                              ),
                              const SizedBox(height: 8),
                              _SecondaryButton(
                                label: _downloading
                                    ? 'Downloading…'
                                    : downloaded
                                        ? '✓ Downloaded'
                                        : (matched ? '✓ On this device' : 'Download'),
                                onTap: _downloading || matched || (offline && !downloaded)
                                    ? null
                                    : (downloaded ? _confirmRemoveDownload : _download),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List.generate(5, (i) {
                                  final starIndex = i + 1;
                                  final filled = starIndex <= rating;
                                  return GestureDetector(
                                    onTap: offline ? null : () => _setRating(starIndex),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: Text(
                                        '★',
                                        style: TextStyle(
                                          fontSize: 22,
                                          color: filled
                                              ? colors.favouriteGold
                                              : (Theme.of(context).brightness == Brightness.light
                                                  ? colors.textMuted
                                                  : colors.surfaceSunken),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(issue.displayTitle, style: text.titleLarge()),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  if (hasNumber) ...[
                                    _RaisedPill(label: '#${issue.number}'),
                                    const SizedBox(width: 8),
                                  ],
                                  _AccentFilledPill(
                                      label: formatLabel,
                                      onTap: offline ? null : _formatAction(issue)),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                [
                                  if (issue.publisher != null) issue.publisher!,
                                  if (issue.year != null) '${issue.year}',
                                  if (issue.language != null) languageName(issue.language!),
                                ].join(' · '),
                                style: text.secondary(),
                              ),
                              if (issue.genres.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final g in issue.genres)
                                      GenreTag(g,
                                          onTap: offline
                                              ? null
                                              : () => openField(
                                                  context, 'genre', g)),
                                  ],
                                ),
                              ],
                              if (_copy case final copy?) ...[
                                const SizedBox(height: 12),
                                _OnThisDevice(
                                  copy,
                                  onMove: copy.isDownload &&
                                          (widget.mover?.supported ?? false)
                                      ? _move
                                      : null,
                                  onDelete: copy.isDownload
                                      ? _confirmRemoveDownload
                                      : null,
                                ),
                              ],
                              Divider(height: 36, color: colors.border),
                              Text('Summary', style: text.eyebrow()),
                              const SizedBox(height: 8),
                              Text(issue.summary ?? '', style: text.body()),
                              Divider(height: 36, color: colors.border),
                              Text('Credits', style: text.eyebrow()),
                              const SizedBox(height: 8),
                              CreditLine('Writer', 'writer', issue.writers,
                                  links: !offline),
                              CreditLine('Artist', 'artist', issue.pencillers,
                                  links: !offline),
                              const SizedBox(height: 18),
                              Text(
                                'Rated: ${issue.ageRating ?? 'Unrated'}${issue.pageCount != null ? ' · ${issue.pageCount} pages' : ''}',
                                style: text.meta(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (!offline)
              _PrevNextBar(issue: issue, onNavigate: (id) => _load(id)),
          ],
        ),
      ],
    );
  }
}

/// The issue page of a comic only on this device (v2.18 Item 6), from what its
/// own ComicInfo.xml says. Nothing here needs a server: favourites, ratings and
/// the reading queue are the server's, so they aren't offered.
class LocalIssueScreen extends StatefulWidget {
  const LocalIssueScreen({
    super.key,
    required this.file,
    required this.onMark,
    required this.onRead,
  });

  final LocalFile file;
  /// Marks the comic read or unread, and gives it back as it now is.
  final Future<LocalFile?> Function(LocalFile file, bool read) onMark;
  final ValueChanged<LocalFile> onRead;

  @override
  State<LocalIssueScreen> createState() => _LocalIssueScreenState();
}

class _LocalIssueScreenState extends State<LocalIssueScreen> {
  late LocalFile _file = widget.file;

  Future<void> _toggleRead() async {
    final file = _file;
    try {
      final updated = await widget.onMark(file, file.readState != 'read');
      if (mounted && updated != null) setState(() => _file = updated);
    } catch (e) {
      ErrorLog.warn('library', "A change to a comic on this device couldn't be saved", e);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("That couldn't be saved.")));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final file = _file;
    final info = file.comicInfo;
    final orientation = MediaQuery.orientationOf(context);
    final coverColumnWidth = orientation == Orientation.portrait ? 190.0 : 210.0;
    final readState = file.readState;
    final pages = file.pageCount ?? info?.pageCount;
    final facts = [
      ?info?.publisher,
      if (info?.year case final year?) '$year',
      if (info?.language case final lang?) languageName(lang),
    ];
    final credits = [
      if (info?.writer case final writer?) ('Writer', writer),
      if (info?.artist case final artist?) ('Artist', artist),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: PillButton(label: '← Back', onTap: () => Navigator.of(context).pop()),
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: coverColumnWidth,
                child: Column(
                  children: [
                    GestureDetector(
                      onTap: file.supported ? () => widget.onRead(file) : null,
                      child: AspectRatio(
                        aspectRatio: AppSpacing.coverRatio,
                        child: Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                            border: Border.all(color: colors.border),
                            boxShadow: [BoxShadow(color: colors.shadowTint, blurRadius: 60, offset: const Offset(0, 20))],
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              LocalCover(file.coverPath),
                              ...coverMarks(
                                  favourite: false,
                                  flagged: false,
                                  percent: barPercent(readState, file.progressPercent)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (file.supported) ...[
                      _PrimaryButton(
                        label: readState == 'read'
                            ? 'Read Again'
                            : (readState == 'reading' ? 'Continue Reading' : 'Start Reading'),
                        onTap: () => widget.onRead(file),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (file.canBeMarked) ...[
                      _SecondaryButton(
                        label: readState == 'read' ? '✓ Read' : 'Mark as Read',
                        onTap: _toggleRead,
                      ),
                      const SizedBox(height: 8),
                    ],
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: colors.surfaceCard,
                        border: Border.all(color: colors.border),
                        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                      ),
                      child: Text(
                        file.status == LocalStatus.deviceOnly
                            ? "Favourites, ratings and the reading queue are kept on your server. This comic isn't in your server library."
                            : 'Favourites, ratings and the reading queue are kept on your server.',
                        style: text.secondary(size: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(info?.displayTitle ?? file.title, style: text.titleLarge()),
                    if (info?.number != null || info?.format != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (info?.number case final number?) ...[
                            _RaisedPill(label: '#$number'),
                            const SizedBox(width: 8),
                          ],
                          if (info?.format case final format?) _FormatLabel(format),
                        ],
                      ),
                    ],
                    if (facts.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(facts.join(' · '), style: text.secondary()),
                    ],
                    if (info != null && info.genres.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      // Labels only: there is no server to list the others.
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [for (final g in info.genres) GenreTag(g, onTap: null)],
                      ),
                    ],
                    const SizedBox(height: 12),
                    _OnThisDevice(file),
                    if (info?.summary case final summary?) ...[
                      Divider(height: 36, color: colors.border),
                      Text('Summary', style: text.eyebrow()),
                      const SizedBox(height: 8),
                      Text(summary, style: text.body()),
                    ],
                    if (credits.isNotEmpty) ...[
                      Divider(height: 36, color: colors.border),
                      Text('Credits', style: text.eyebrow()),
                      const SizedBox(height: 8),
                      for (final (role, names) in credits)
                        CreditLine(role, '', [for (final n in names.split(',')) if (n.trim().isNotEmpty) Credit(null, n.trim())], links: false),
                    ],
                    const SizedBox(height: 18),
                    Text(
                      [
                        if (info?.ageRating case final rating?) 'Rated: $rating',
                        if (pages != null) '$pages ${pages == 1 ? 'page' : 'pages'}',
                      ].join(' · '),
                      style: text.meta(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// A format a device-only comic names, as a label: there is no list to open.
class _FormatLabel extends StatelessWidget {
  final String label;
  const _FormatLabel(this.label);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        border: Border.all(color: colors.accent),
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
      ),
      child: Text(label,
          style: AppText.of(context)
              .label(size: 12, weight: FontWeight.w700, color: colors.accentText)),
    );
  }
}

// The file this issue is read from on this device.
class _OnThisDevice extends StatelessWidget {
  final LocalFile file;
  /// Set for a download that can be moved into a folder.
  final VoidCallback? onMove;
  /// Set for a download: deletes it, as the side bar does (v2.18 Item 4).
  final VoidCallback? onDelete;
  const _OnThisDevice(this.file, {this.onMove, this.onDelete});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final bytes = file.sizeBytes;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.cardFill,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ON THIS DEVICE', style: text.eyebrow()),
                const SizedBox(height: 4),
                Text(file.fileName, style: text.label(size: 14)),
                Text(
                  [
                    file.fullLocation,
                    if (bytes != null) bytesWords(bytes),
                    if (file.status == LocalStatus.deviceOnly) 'Device only',
                  ].join(' · '),
                  style: text.meta(size: 12),
                ),
                if (onMove != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Move it to a folder to see it in your file manager and '
                    'keep it if the app is uninstalled. Still one copy.',
                    style: text.secondary(size: 12),
                  ),
                ],
              ],
            ),
          ),
          if (onMove != null || onDelete != null) ...[
            const SizedBox(width: 16),
            // Both buttons as wide as the wider one.
            IntrinsicWidth(
             child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onMove != null)
                  _BoxButton('Move to a folder', onMove!,
                      colour: colors.textPrimary),
                if (onMove != null && onDelete != null)
                  const SizedBox(height: 8),
                if (onDelete != null)
                  _BoxButton('Delete download', onDelete!,
                      colour: Theme.of(context).colorScheme.error),
              ],
             ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BoxButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;
  final Color colour;
  const _BoxButton(this.label, this.onPressed, {required this.colour});

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: colour,
          side: BorderSide(color: AppColors.of(context).borderStrong),
          minimumSize: const Size(0, 40),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd)),
        ),
        child: Text(label),
      );
}

class _PrevNextBar extends StatelessWidget {
  final Issue issue;
  final ValueChanged<int> onNavigate;

  const _PrevNextBar({required this.issue, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Row(
        children: [
          Expanded(
            child: _NavButton(
              label: '← Previous',
              enabled: issue.prevIssueId != null,
              onTap: () => onNavigate(issue.prevIssueId!),
            ),
          ),
          const SizedBox(width: 14),
          Text(
            issue.displayTitle,
            style: AppText.of(context).meta(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: _NavButton(
              label: 'Next →',
              enabled: issue.nextIssueId != null,
              onTap: () => onNavigate(issue.nextIssueId!),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  const _NavButton({required this.label, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Opacity(
      opacity: enabled ? 1 : 0.35,
      child: Material(
        color: colors.surfaceCard,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          onTap: enabled ? onTap : null,
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: colors.border),
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            ),
            child: Text(label, style: AppText.of(context).label(size: 13)),
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _PrimaryButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.of(context).accent,
      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        onTap: onTap,
        child: Container(
          width: double.infinity,
          height: 36,
          alignment: Alignment.center,
          child: Text(label, style: AppText.of(context).label(size: 13, color: Colors.white), textAlign: TextAlign.center),
        ),
      ),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  // In Favourites: gold words and no border.
  final bool gold;
  // Queued: accent words and an accent border (v2.18 Item 3).
  final bool accent;
  final IconData? icon;
  const _SecondaryButton(
      {required this.label,
      required this.onTap,
      this.gold = false,
      this.accent = false,
      this.icon});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Material(
      color: colors.surfaceRaised,
      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        onTap: onTap,
        child: Container(
          width: double.infinity,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: gold
                ? null
                : Border.all(color: accent ? colors.accent : colors.border),
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon,
                    size: 15,
                    color: accent ? colors.accentText : colors.textSecondary),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(label,
                    style: AppText.of(context).label(
                        size: 13,
                        color: gold
                            ? colors.favouriteText
                            : (accent ? colors.accentText : null)),
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RaisedPill extends StatelessWidget {
  final String label;
  const _RaisedPill({required this.label});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
      ),
      child: Text(label, style: AppText.of(context).label(size: 12, weight: FontWeight.w700)),
    );
  }
}

class _AccentFilledPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const _AccentFilledPill({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.of(context).accent,
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
      ),
      child: Text(label, style: AppText.of(context).label(size: 12, weight: FontWeight.w700, color: Colors.white)),
      ),
    );
  }
}

