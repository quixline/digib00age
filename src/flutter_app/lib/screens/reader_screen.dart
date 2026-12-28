import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/issue.dart';
import '../services/archive_listing.dart';
import '../services/unreadable_wording.dart';
import '../services/file_catalogue.dart';
import '../services/api_service.dart';
import '../services/settings_service.dart';
import '../services/local_cbz_service.dart';
import '../services/rar_unpacker.dart';
import '../services/sync_store.dart';
import '../services/download_service.dart';
import '../services/sync_service.dart';
import '../services/device_library.dart';
import '../models/downloaded_issue.dart';
import '../models/held_issue.dart';
import '../models/matched_issue.dart';
import '../services/issue_check.dart';
import '../services/next_issue.dart';
import '../widgets/comic_page_view.dart';
import '../widgets/reader_fit.dart';
import '../widgets/download_notices.dart';
import '../widgets/toolbar_overlay.dart';
import '../widgets/unreadable_message.dart';
import '../theme/tokens.dart';
import 'copy_reader.dart';
import '../services/error_log.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Server-mode reader
// ─────────────────────────────────────────────────────────────────────────────

class ReaderScreen extends StatefulWidget {
  final int issueId;
  final ApiService api;
  final SettingsService settings;
  final SyncService sync;

  const ReaderScreen({
    super.key,
    required this.issueId,
    required this.api,
    required this.settings,
    required this.sync,
  });

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final _pageViewKey = GlobalKey<ComicPageViewState>();

  Issue? _issue;
  List<String> _pageUrls = [];
  bool _loading = true;
  String? _error;
  int _currentPage = 0;
  late ReadingMode _mode;
  // Each mode keeps its own fit, for this comic only (v2.13 Item 7).
  final _fits = {for (final m in ReadingMode.values) m: m.defaultFit};
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.settings.readingMode == 'page' ? ReadingMode.page : ReadingMode.scroll;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _load();
  }

  // Deliberately doesn't restore edgeToEdge here — see build()'s PopScope
  // instead. pushReplacementNamed (advancing to the next issue) disposes
  // this screen too, but its MaterialPageRoute transition means dispose()
  // here can run AFTER the new ReaderScreen's initState() has already
  // re-asserted immersiveSticky, silently undoing it and leaving system UI
  // (status bar +, on some devices, a persistent nav dock) visible for the
  // rest of the reading session. Restoring only on an actual pop (via
  // PopScope, which fires deterministically before disposal) means a
  // same-series issue-to-issue advance never toggles system UI at all.
  @override
  void dispose() {
    // Anything queued by a failed page turn gets another chance on the way out.
    widget.sync.syncNow();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        widget.api.getIssue(widget.issueId),
        widget.api.getPages(widget.issueId),
      ]);
      final issue = results[0] as Issue;
      final pagesData = results[1] as Map<String, dynamic>;
      final pageCount = pagesData['page_count'] as int;
      final urls = List.generate(pageCount, (i) => widget.api.pageUrl(widget.issueId, i));
      if (!mounted) return;
      setState(() {
        _issue = issue;
        _pageUrls = urls;
        _currentPage = issue.currentPage.clamp(0, (pageCount - 1).clamp(0, 999999));
        _loading = false;
      });
    } catch (e) {
      ErrorLog.warn('reader', "Couldn't open issue ${widget.issueId} from the server", e);
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  void _onPageChanged(int page) {
    setState(() => _currentPage = page);
    widget.sync.postStreamed(
      widget.issueId,
      currentPage: page,
      status: page == _pageUrls.length - 1 ? 'read' : null,
    );
  }

  bool _sliderMoved = false;

  // Page mode reports the page as the slider moves; scroll mode doesn't report
  // a jump, so the page is recorded when the slider is let go (BUG-068).
  void _onSliderReleased() {
    if (_sliderMoved && _mode == ReadingMode.scroll) {
      _onPageChanged(_currentPage);
    }
    _sliderMoved = false;
  }

  void _onModeChanged(ReadingMode m) {
    setState(() => _mode = m);
    // Remembered for the next issue opened. The enum names are the stored values.
    widget.settings.readingMode = m.name;
    _pageViewKey.currentState?.resetZoom();
  }

  void _onFitChanged(ReaderFit fit) => setState(() => _fits[_mode] = fit);

  void _onPrevPage() => _pageViewKey.currentState?.prevPage();

  // Reaching the last page no longer auto-pops the next-issue sheet (it used
  // to fire the instant _onPageChanged saw the last index, however the user
  // got there — swipe, scroll estimate, or slider drag — which interrupted
  // reading that page's own content). It now only shows when the reader
  // deliberately tries to advance past the last page: tapping this button,
  // or an overscroll attempt (see onOverscrollNext below). Mirrors the web
  // reader's goNext() fix (commit d5bf08d).
  void _onNextPage() {
    if (_currentPage == _pageUrls.length - 1) {
      _showNextIssuePrompt();
      return;
    }
    _pageViewKey.currentState?.nextPage();
  }

  void _onDoubleTapMiddle() => _pageViewKey.currentState?.toggleZoom();

  void _handleOverscrollNext() {
    if (_currentPage == _pageUrls.length - 1) _showNextIssuePrompt();
  }

  bool _nextPromptOpen = false;

  void _showNextIssuePrompt() {
    if (_nextPromptOpen || _issue?.nextIssueId == null) return;
    final nextId = _issue!.nextIssueId!;
    _nextPromptOpen = true;
    showDialog<void>(
      context: context,
      builder: (_) => _NextIssueDialog(
        nextIssueId: nextId,
        api: widget.api,
        onOpen: () {
          Navigator.of(context).pop();
          Navigator.of(context).pushReplacementNamed('/reader', arguments: nextId);
        },
      ),
    ).whenComplete(() => _nextPromptOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_loading) {
      body = const Scaffold(body: Center(child: CircularProgressIndicator()));
    } else if (_error != null) {
      body = Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    } else {
      final issue = _issue!;
      final pageCount = _pageUrls.length;
      final label = issue.number != null ? '${issue.series} #${issue.number}' : issue.series;

      body = Scaffold(
        backgroundColor: Colors.black,
        body: ToolbarOverlay(
          mode: _mode,
          onPrevPage: _onPrevPage,
          onNextPage: _onNextPage,
          onDoubleTapMiddle: _onDoubleTapMiddle,
          zoomed: _zoomed,
          onBack: () => Navigator.of(context).pop(),
          topBar: _TopBar(
            title: label,
            currentPage: _currentPage,
            pageCount: pageCount,
            onBack: () => Navigator.of(context).pop(),
          ),
          bottomBar: _BottomBar(
            currentPage: _currentPage,
            pageCount: pageCount,
            mode: _mode,
            onModeChanged: _onModeChanged,
            fit: _fits[_mode]!,
            onFitChanged: _onFitChanged,
            onSliderChanged: (v) {
              _sliderMoved = true;
              setState(() => _currentPage = v);
              _pageViewKey.currentState?.jumpToPage(v);
            },
            onSliderReleased: _onSliderReleased,
          ),
          child: ComicPageView(
            key: _pageViewKey,
            pageUrls: _pageUrls,
            mode: _mode,
            fit: _fits[_mode],
            initialPage: _currentPage,
            onPageChanged: _onPageChanged,
            onOverscrollNext: _handleOverscrollNext,
            onZoomChanged: (z) => setState(() => _zoomed = z),
          ),
        ),
      );
    }
    // Only restore system UI on an actual pop — see the note on dispose()
    // above for why that (not dispose) is the reliable place to do it.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
      child: body,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Local file reader
// ─────────────────────────────────────────────────────────────────────────────

// Route arguments for '/reader/local'. issueId is only set when opening a
// DownloadedIssue (v2.5 Item 3) — arbitrary files picked via the file picker
// or "Open With" pass issueId: null and behave exactly as before this item.
class LocalReaderArgs {
  /// A path, or a content link.
  final String filePath;
  final int? issueId;
  /// A picked file's own name, which a link doesn't show.
  final String? name;
  /// Where its cache copy was kept, when every file was copied.
  final String? oldPath;
  const LocalReaderArgs(this.filePath,
      {this.issueId, this.name, this.oldPath});
}

/// The reader for a server issue: the copy on this device if there is one, a
/// download before a matched file, otherwise streamed. Call it once per route, not from a route's builder, so
/// that removing a download doesn't swap the screen being read.
Widget readerForIssue(
  int issueId, {
  required ApiService api,
  required SettingsService settings,
  required LocalCbzService localCbz,
  required DownloadService downloads,
  required SyncStore syncStore,
  required SyncService sync,
}) {
  final download = downloads.findByIssueId(issueId);
  if (download != null && File(download.localFilePath).existsSync()) {
    return LocalReaderScreen(
      filePath: download.localFilePath,
      settings: settings,
      localCbz: localCbz,
      issueId: issueId,
      syncStore: syncStore,
      downloads: downloads,
      syncService: sync,
    );
  }
  final link = sync.copies?.links.find(issueId);
  if (link != null) {
    return CopyReader(
      issueId: issueId,
      fingerprint: link.fingerprint,
      api: api,
      settings: settings,
      localCbz: localCbz,
      downloads: downloads,
      syncStore: syncStore,
      sync: sync,
    );
  }
  return ReaderScreen(
      issueId: issueId, api: api, settings: settings, sync: sync);
}

class LocalReaderScreen extends StatefulWidget {
  final String filePath;
  final SettingsService settings;
  final LocalCbzService localCbz;
  final int? issueId;
  final SyncStore? syncStore; // required iff issueId != null
  final DownloadService? downloads; // required iff issueId != null
  final SyncService? syncService; // required iff issueId != null
  final DeviceLibrary? library; // required iff issueId == null
  final String? name; // see LocalReaderArgs
  final String? oldPath; // see LocalReaderArgs
  final FileCatalogue? files; // for taking a file that has gone off the list

  const LocalReaderScreen({
    super.key,
    required this.filePath,
    required this.settings,
    required this.localCbz,
    this.issueId,
    this.syncStore,
    this.downloads,
    this.syncService,
    this.library,
    this.name,
    this.oldPath,
    this.files,
  }) : assert(issueId != null || library != null);

  /// How long opening a download waits to hear the server's place.
  static const openTimeout = Duration(seconds: 2);

  @override
  State<LocalReaderScreen> createState() => _LocalReaderScreenState();
}

class _LocalReaderScreenState extends State<LocalReaderScreen> {
  final _pageViewKey = GlobalKey<LocalComicPageViewState>();

  int _pageCount = 0;
  bool _loading = true;
  String? _error;
  // A device file that couldn't be got at, as opposed to one that isn't a comic.
  // Why a CBR can't be read, when that is what went wrong (v2.9 Item 5).
  UnreadableReason? _unreadable;
  bool _unreachable = false;
  // Whether that file is on the Local files page.
  bool _listed = false;
  // Whether this reader has a link open, or on its way.
  bool _holding = false;
  int _currentPage = 0;
  late ReadingMode _mode;
  // See _ReaderScreenState._fits.
  final _fits = {for (final m in ReadingMode.values) m: m.defaultFit};
  bool _zoomed = false;
  bool _downloading = false;
  // The saved place of a file that isn't a download; null if it couldn't be
  // read, and then nothing is saved over it.
  DeviceComic? _comic;
  // Such a file's pages, once read.
  String? _fingerprint;

  // The link of a matched file. Asked each time: the match may be lost while
  // reading, and the file's place is then the tablet's again.
  MatchedIssue? get _link {
    final fingerprint = _fingerprint;
    if (widget.issueId != null || fingerprint == null) return null;
    return widget.syncService?.copies?.links.forFingerprint(fingerprint);
  }

  // The issue being read, if this is a copy of one.
  int? get _issueId => widget.issueId ?? _link?.issueId;

  @override
  void initState() {
    super.initState();
    _mode = widget.settings.readingMode == 'page' ? ReadingMode.page : ReadingMode.scroll;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _problems = widget.localCbz.problems.listen(_onProblem);
    _load();
  }

  // A CBR that can't be unpacked because the tablet is full (v2.9 Item 4).
  StreamSubscription<UnpackError>? _problems;

  void _onProblem(UnpackError problem) {
    if (problem == UnpackError.noSpace && mounted) {
      _say("There isn't enough space on this tablet to read this comic.");
    }
  }

  // See ReaderScreen.dispose() — same reasoning, same fix: restore system UI
  // only on an actual pop (PopScope, in build()), never here.
  @override
  void dispose() {
    unawaited(_problems?.cancel());
    widget.syncService?.syncNow();
    widget.localCbz.clear();
    if (_holding) widget.localCbz.close(widget.filePath);
    super.dispose();
  }

  // A link has to be opened before it can be read. dispose() closes it.
  Future<void> _openLink() async {
    _holding = true;
    try {
      await widget.localCbz.open(widget.filePath);
    } catch (_) {
      _holding = false;
      rethrow;
    }
  }

  // Only counts pages up front — LocalComicPageView reads each page's bytes
  // on demand as it's built. Eagerly decoding every page here (as this used
  // to) held the whole issue's worth of image bytes in memory at once; for a
  // large CBZ that was enough sustained memory pressure to get the app killed
  // by Android's low-memory killer shortly after opening, even once BUG-020's
  // pick-time OOM crash was fixed (docs/archive/bugs-fixed-archive.md).
  Future<void> _load() async {
    try {
      // A path is read at once, without waiting.
      if (isContentLink(widget.filePath)) {
        await _openLink();
        if (!mounted) return;
      }
      final pageCount = widget.localCbz.listPages(widget.filePath).length;
      var placeUnread = false;
      if (widget.issueId == null) {
        try {
          final fingerprint = widget.localCbz.fingerprint(widget.filePath);
          _fingerprint = fingerprint;
          _comic = await openDeviceComic(
            widget.library!,
            widget.settings,
            fingerprint: fingerprint,
            name: _fileTitle,
            location: widget.filePath,
            oldLocation: widget.oldPath,
            pageCount: pageCount,
          );
        } catch (e) {
          ErrorLog.warn('reader', "Couldn't load the saved place for a comic on this device", e);
          placeUnread = true;
        }
        if (!mounted) return;
      }
      final issueId = _issueId;
      final checking =
          issueId == null ? null : widget.syncService!.openCheck(issueId);
      // A short wait for the server's place. After that the copy opens from
      // the saved page, and a later answer doesn't move it.
      await checking?.timeout(
        LocalReaderScreen.openTimeout,
        onTimeout: () => const IssueCheck.unreached(),
      );
      // A match lost just now has left its place with the file.
      if (widget.issueId == null && issueId != null && _issueId == null) {
        try {
          _comic = await widget.library!.find(_fingerprint!) ?? _comic;
        } catch (e) {
          ErrorLog.warn('reader', "Couldn't load the saved place for a comic on this device", e);
          placeUnread = true;
        }
      }
      if (!mounted) return;
      setState(() {
        _pageCount = pageCount;
        _currentPage = _resumePage(pageCount);
        _loading = false;
      });
      // A one-page comic has no page to turn: opening it is reading it.
      final reading = _issueId;
      if (reading != null &&
          pageCount == 1 &&
          widget.syncStore!.find(reading)?.status != 'read') {
        _onPageChanged(0);
      }
      if (placeUnread) _say("Couldn't load your saved place for this file.");
      // Notices wait for the answer, however late it is.
      if (checking != null) unawaited(checking.then(_showNotices));
    } catch (e) {
      ErrorLog.warn('reader', "Couldn't open a comic from this device", e);
      final unreachable = widget.issueId == null &&
          (e is FileSystemException || e is PlatformException);
      final listed = unreachable && await _isListed();
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _unreadable = e is ArchiveUnreadable ? e.reason : null;
        _unreachable = unreachable;
        _listed = listed;
        _loading = false;
      });
    }
  }

  Future<bool> _isListed() async {
    try {
      final opened = await widget.files?.opened() ?? const [];
      return opened.any((f) => f.location == widget.filePath);
    } catch (_) {
      return false;
    }
  }

  Future<void> _removeFromList() async {
    final navigator = Navigator.of(context);
    await widget.files!.removeOpened(widget.filePath);
    unawaited(widget.localCbz.release(widget.filePath));
    navigator.pop();
  }

  Widget _errorBody() {
    if (_unreachable) return _cantOpen();
    final reason = _unreadable;
    if (reason != null) {
      return UnreadableMessage(reason,
          onBack: () => Navigator.of(context).pop());
    }
    return Text(_error!, style: const TextStyle(color: Colors.redAccent));
  }

  Widget _cantOpen() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            "This file can't be opened. It may have been moved, renamed or "
            'deleted. Choose it again to carry on where you left off.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back'),
              ),
              if (_listed)
                OutlinedButton(
                  onPressed: _removeFromList,
                  child: const Text('Remove from list'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showNotices(IssueCheck check) async {
    if (!mounted) return;
    // The labels may have just been updated.
    setState(() {});
    // The notices are about downloads.
    if (widget.issueId == null) return;
    // Also true when it was found missing earlier and can't be asked about now.
    if (_download?.notOnServer ?? false) {
      _say('This issue is no longer on your server. Your copy and your place '
          'are kept.');
      return;
    }
    switch (check.change) {
      case IssueChange.pages:
        final choice = await showChangedCopyNotice(context, _title);
        if (choice == ChangedChoice.downloadAgain && mounted) {
          await _redownload(discardProgress: false);
        }
      case IssueChange.differentComic:
        final choice = await showDifferentComicNotice(context);
        if (!mounted) return;
        if (choice == DifferentChoice.replace) {
          await _redownload(discardProgress: true);
        } else if (choice == DifferentChoice.remove) {
          final navigator = Navigator.of(context);
          await widget.syncService!.discard(widget.issueId!);
          navigator.pop();
        }
      case IssueChange.none:
      case IssueChange.labels:
        break;
    }
  }

  void _say(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  // No pages are shown meanwhile: the file is replaced under the reader.
  Future<void> _redownload({required bool discardProgress}) async {
    final issueId = widget.issueId!;
    setState(() => _downloading = true);
    try {
      await widget.syncService!
          .redownload(issueId, discardProgress: discardProgress);
    } catch (e) {
      ErrorLog.warn('download', "Couldn't download issue $issueId again", e);
      if (!mounted) return;
      setState(() => _downloading = false);
      _say(downloadFailure(e));
      return;
    }
    if (!mounted) return;
    widget.localCbz.clear();
    Navigator.of(context).pushReplacementNamed('/reader', arguments: issueId);
  }

  // A download's place is its sync record, as is a matched file's if it has
  // one; otherwise a file's is in the device library.
  int _resumePage(int pageCount) {
    int? page;
    final issueId = widget.issueId;
    if (issueId == null) {
      final linked = _issueId;
      page = (linked == null
              ? null
              : widget.syncStore!.find(linked)?.currentPage) ??
          _comic?.currentPage;
    } else {
      final record = widget.syncStore!.find(issueId);
      // Downloads were once kept by path too. That place stays until there is
      // a record, so that just looking doesn't lose it.
      if (record == null) {
        page = widget.settings.getLocalProgress(widget.filePath)?.currentPage;
      } else {
        page = record.currentPage;
        widget.settings.removeLocalProgress(widget.filePath);
      }
    }
    return (page ?? 0).clamp(0, math.max(pageCount - 1, 0));
  }

  // The file name of a download is its issue id (BUG-065).
  DownloadedIssue? get _download => widget.issueId == null
      ? null
      : widget.downloads?.findByIssueId(widget.issueId!);

  String get _fileTitle =>
      widget.localCbz.titleFromPath(widget.name ?? widget.filePath);

  // An issue is named as the server names it.
  String get _title {
    final HeldIssue? issue = _download ?? _link;
    if (issue == null) return _fileTitle;
    return issue.number != null
        ? '${issue.series} #${issue.number}'
        : issue.series;
  }

  void _onPageChanged(int page) {
    setState(() => _currentPage = page);
    final issueId = _issueId;
    if (issueId == null) {
      final comic = _comic?.turnedTo(page, DateTime.now().toUtc());
      if (comic != null) {
        _comic = comic;
        // A save that fails must not interrupt reading; the next page turn
        // saves again.
        widget.library!.save(comic).catchError((Object e) {
          ErrorLog.warn('reader', "Couldn't save the place in a comic on this device", e);
        });
      }
    } else {
      widget.syncStore!.recordProgress(
        issueId,
        currentPage: page,
        status: page == _pageCount - 1 ? 'read' : 'reading',
      );
      // Saved first, then sent straight away.
      widget.syncService!.syncNow();
    }
  }

  bool _sliderMoved = false;

  // Page mode reports the page as the slider moves; scroll mode doesn't report
  // a jump, so the page is recorded when the slider is let go (BUG-068).
  void _onSliderReleased() {
    if (_sliderMoved && _mode == ReadingMode.scroll) {
      _onPageChanged(_currentPage);
    }
    _sliderMoved = false;
  }

  void _onModeChanged(ReadingMode m) {
    setState(() => _mode = m);
    widget.settings.readingMode = m.name; // see ReaderScreen._onModeChanged
    _pageViewKey.currentState?.resetZoom();
  }

  void _onFitChanged(ReaderFit fit) => setState(() => _fits[_mode] = fit);

  void _onPrevPage() => _pageViewKey.currentState?.prevPage();

  // See ReaderScreen._onNextPage — same fix, same reasoning: only offer the
  // next issue on a deliberate advance attempt, never automatically on
  // arrival at the last page.
  void _onNextPage() {
    if (_currentPage == _pageCount - 1) {
      _showNextIssuePrompt();
      return;
    }
    _pageViewKey.currentState?.nextPage();
  }

  void _onDoubleTapMiddle() => _pageViewKey.currentState?.toggleZoom();

  void _handleOverscrollNext() {
    if (_currentPage == _pageCount - 1) _showNextIssuePrompt();
  }

  bool _nextPromptOpen = false;

  // What comes next is asked at the time, so the prompt is one at a time from
  // the question until it is closed.
  Future<void> _showNextIssuePrompt() async {
    final issueId = _issueId;
    if (_nextPromptOpen || issueId == null) return;
    _nextPromptOpen = true;
    try {
      final step = await widget.syncService!.nextAfter(issueId);
      // The answer may take a moment: not if the reader has moved on, or
      // something else is now in front.
      if (!mounted ||
          _downloading ||
          _currentPage != _pageCount - 1 ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      final String message;
      var openLabel = 'Next issue';
      final int? openId;
      switch (step) {
        case NoNext():
          return;
        case OfferIssue():
          message = _upNext(step.series, step.number);
          openId = step.issueId;
        case NotDownloaded():
          message = step.number != null
              ? "#${step.number} isn't downloaded"
              : "The next issue isn't downloaded";
          openLabel = 'Open #${step.later?.number}';
          openId = step.later?.issueId;
      }
      await showDialog<void>(
        context: context,
        builder: (_) => _NextIssueDialog(
          message: message,
          openLabel: openLabel,
          onOpen: openId == null
              ? null
              : () {
                  Navigator.of(context).pop();
                  Navigator.of(context)
                      .pushReplacementNamed('/reader', arguments: openId);
                },
        ),
      );
    } finally {
      _nextPromptOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _title;
    final Widget body;

    if (_loading || _downloading) {
      body = Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(_downloading ? 'Downloading…' : title,
                  style: const TextStyle(color: Colors.white54)),
            ],
          ),
        ),
      );
    } else if (_error != null) {
      body = Scaffold(
        body: Center(
          child: _errorBody(),
        ),
      );
    } else {
      final pageCount = _pageCount;

      body = Scaffold(
        backgroundColor: Colors.black,
        body: ToolbarOverlay(
          mode: _mode,
          onPrevPage: _onPrevPage,
          onNextPage: _onNextPage,
          onDoubleTapMiddle: _onDoubleTapMiddle,
          zoomed: _zoomed,
          onBack: () => Navigator.of(context).pop(),
          topBar: _TopBar(
            title: title,
            currentPage: _currentPage,
            pageCount: pageCount,
            onBack: () => Navigator.of(context).pop(),
          ),
          bottomBar: _BottomBar(
            currentPage: _currentPage,
            pageCount: pageCount,
            mode: _mode,
            onModeChanged: _onModeChanged,
            fit: _fits[_mode]!,
            onFitChanged: _onFitChanged,
            onSliderChanged: (v) {
              _sliderMoved = true;
              setState(() => _currentPage = v);
              _pageViewKey.currentState?.jumpToPage(v);
            },
            onSliderReleased: _onSliderReleased,
          ),
          child: LocalComicPageView(
            key: _pageViewKey,
            filePath: widget.filePath,
            localCbz: widget.localCbz,
            pageCount: pageCount,
            mode: _mode,
            fit: _fits[_mode],
            initialPage: _currentPage,
            onPageChanged: _onPageChanged,
            onOverscrollNext: _handleOverscrollNext,
            onZoomChanged: (z) => setState(() => _zoomed = z),
          ),
        ),
      );
    }
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
      child: body,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared toolbar widgets
// ─────────────────────────────────────────────────────────────────────────────

class _TopBar extends StatelessWidget {
  final String title;
  final int currentPage;
  final int pageCount;
  final VoidCallback onBack;

  const _TopBar({
    required this.title,
    required this.currentPage,
    required this.pageCount,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        8,
        MediaQuery.of(context).padding.top + 4,
        16,
        16,
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: onBack,
          ),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '${currentPage + 1} / $pageCount',
            style: const TextStyle(color: Colors.white60, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  final int currentPage;
  final int pageCount;
  final ReadingMode mode;
  final ValueChanged<ReadingMode> onModeChanged;
  final ReaderFit fit;
  final ValueChanged<ReaderFit> onFitChanged;
  final ValueChanged<int> onSliderChanged;
  final VoidCallback onSliderReleased;

  const _BottomBar({
    required this.currentPage,
    required this.pageCount,
    required this.mode,
    required this.onModeChanged,
    required this.fit,
    required this.onFitChanged,
    required this.onSliderChanged,
    required this.onSliderReleased,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).padding.bottom + 12,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pageCount > 1)
            Slider(
              value: currentPage.toDouble(),
              min: 0,
              max: (pageCount - 1).toDouble(),
              divisions: pageCount > 1 ? pageCount - 1 : null,
              onChanged: (v) => onSliderChanged(v.round()),
              onChangeEnd: (_) => onSliderReleased(),
            ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Mode toggle — segmented pill control
              Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ModeButton(
                      icon: Icons.swap_vert,
                      label: 'Scroll',
                      selected: mode == ReadingMode.scroll,
                      onTap: () => onModeChanged(ReadingMode.scroll),
                    ),
                    _ModeButton(
                      icon: Icons.chrome_reader_mode,
                      label: 'Page',
                      selected: mode == ReadingMode.page,
                      onTap: () => onModeChanged(ReadingMode.page),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              _FitPill(fit: fit, onChanged: onFitChanged),
            ],
          ),
        ],
      ),
    );
  }
}

/// The fit in use, which opens the four choices upward when tapped.
class _FitPill extends StatefulWidget {
  final ReaderFit fit;
  final ValueChanged<ReaderFit> onChanged;

  const _FitPill({required this.fit, required this.onChanged});

  @override
  State<_FitPill> createState() => _FitPillState();
}

class _FitPillState extends State<_FitPill> {
  static const _rowHeight = 48.0;
  static const _menuWidth = 224.0;
  bool _open = false;

  Future<void> _show() async {
    final pill = context.findRenderObject()! as RenderBox;
    final screen =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final corner = pill.localToGlobal(Offset.zero, ancestor: screen);
    final height = ReaderFit.values.length * _rowHeight + 8;
    final menu = Rect.fromLTWH(corner.dx, corner.dy - height - 8, _menuWidth, height);
    const colours = AppColors.dark;
    setState(() => _open = true);
    final chosen = await showMenu<ReaderFit>(
      context: context,
      position: RelativeRect.fromRect(menu, Offset.zero & screen.size),
      constraints: const BoxConstraints.tightFor(width: _menuWidth),
      color: colours.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colours.borderStrong),
      ),
      menuPadding: const EdgeInsets.all(4),
      items: [
        for (final fit in ReaderFit.values)
          PopupMenuItem<ReaderFit>(
            value: fit,
            height: _rowHeight,
            padding: EdgeInsets.zero,
            child: Container(
              height: _rowHeight,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: fit == widget.fit
                    ? colours.accent.withValues(alpha: 0.22)
                    : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 30,
                    child: fit == widget.fit
                        ? Icon(Icons.check, size: 18, color: colours.accentHover)
                        : null,
                  ),
                  Flexible(
                    child: Text(
                      fit.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        color: colours.textPrimary,
                        fontWeight:
                            fit == widget.fit ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
    if (mounted) setState(() => _open = false);
    if (chosen != null && chosen != widget.fit) widget.onChanged(chosen);
  }

  @override
  Widget build(BuildContext context) {
    // The reader is dark whatever the theme: the dark palette's own colours.
    const colours = AppColors.dark;
    return GestureDetector(
      onTap: _show,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: colours.textPrimary.withValues(alpha: _open ? 0.22 : 0.1),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: colours.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.fit.label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: colours.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              _open ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              size: 20,
              color: colours.textPrimary,
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? Colors.white.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: selected ? Colors.white : Colors.white38,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                color: selected ? Colors.white : Colors.white38,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Next issue prompt
// ─────────────────────────────────────────────────────────────────────────────

String _upNext(String series, String? number) =>
    number != null ? 'Up next: $series #$number' : 'Up next: $series';

class _NextIssueDialog extends StatefulWidget {
  // A streamed issue passes nextIssueId and api, and this widget fetches the
  // next issue's series and number for its message. A download has already
  // worked out what to say, and passes the message.
  final int? nextIssueId;
  final ApiService? api;
  final String? message;
  final String openLabel;
  // Null when there is nothing to open.
  final VoidCallback? onOpen;

  const _NextIssueDialog({
    this.nextIssueId,
    this.api,
    this.message,
    this.openLabel = 'Next issue',
    required this.onOpen,
  }) : assert(message != null || (nextIssueId != null && api != null));

  @override
  State<_NextIssueDialog> createState() => _NextIssueDialogState();
}

class _NextIssueDialogState extends State<_NextIssueDialog> {
  late String _message = widget.message ?? _upNext('…', null);

  @override
  void initState() {
    super.initState();
    if (widget.message == null) _loadNext();
  }

  Future<void> _loadNext() async {
    try {
      final issue = await widget.api!.getIssue(widget.nextIssueId!);
      if (mounted) {
        setState(() => _message = _upNext(issue.series, issue.number));
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // Centered rather than pinned to the bottom: a bottom sheet's buttons can
    // end up underneath a device's own system UI (status bar, or on some OEM
    // tablets a persistent nav dock) if that reclaims screen space after a
    // route transition. A centered dialog isn't anchored to either screen
    // edge, so it's never exposed to that class of problem regardless of
    // platform/device — the real fix for that is ReaderScreen/
    // LocalReaderScreen's PopScope-based system-UI handling; this is the
    // second, independent layer that makes the prompt itself robust too.
    return Dialog(
      backgroundColor: colors.surfaceRaised,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle, color: Colors.greenAccent, size: 40),
            const SizedBox(height: 12),
            Text(
              'Issue complete',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: colors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              _message,
              style: TextStyle(color: colors.textSecondary),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Stay here'),
                ),
                if (widget.onOpen != null)
                  FilledButton.icon(
                    onPressed: widget.onOpen,
                    icon: const Icon(Icons.arrow_forward),
                    label: Text(widget.openLabel),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
