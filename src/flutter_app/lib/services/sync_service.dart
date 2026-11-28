import 'dart:async';

import '../models/issue.dart';
import 'api_service.dart';
import 'download_service.dart';
import 'issue_check.dart';
import 'next_issue.dart';
import 'settings_service.dart';
import 'sync_store.dart';

class SyncResult {
  final int pushed;
  final int serverWon;
  final int failed;
  SyncResult({required this.pushed, required this.serverWon, required this.failed});

  bool get hadWork => pushed + serverWon + failed > 0;

  SyncResult operator +(SyncResult other) => SyncResult(
        pushed: pushed + other.pushed,
        serverWon: serverWon + other.serverWon,
        failed: failed + other.failed,
      );
}

/// What asking the server about a downloaded issue found.
class IssueCheck {
  /// False if the server couldn't be asked.
  final bool reached;
  final IssueChange change;
  final bool notOnServer;
  final Issue? server;

  const IssueCheck({
    this.change = IssueChange.none,
    this.notOnServer = false,
    this.server,
  }) : reached = true;

  const IssueCheck.unreached()
      : reached = false,
        change = IssueChange.none,
        notOnServer = false,
        server = null;
}

// The one place reading progress leaves the device: the queue of unsent
// progress (SyncStore), a streamed issue's page turns, and marking read or
// unread. What the server replies is reconciled here, and downloads are checked
// against the server's issues.
class SyncService {
  final ApiService api;
  final SyncStore store;
  final SettingsService settings;
  final DownloadService downloads;

  SyncService(this.api, this.store, this.settings, this.downloads);

  static const _lastSyncedKey = 'last_synced_at';

  DateTime? get lastSyncedAt {
    final raw = settings.prefs.getString(_lastSyncedKey);
    return raw != null ? DateTime.parse(raw) : null;
  }

  Future<SyncResult>? _running;
  bool _again = false;

  /// Sends what is waiting. Only one send runs at a time: a call made while one
  /// is running gets the same result, and what was recorded meanwhile goes in a
  /// further send before it completes.
  Future<SyncResult> syncNow() {
    _again = true;
    return _running ??= _drain();
  }

  Future<SyncResult> _drain() async {
    var total = SyncResult(pushed: 0, serverWon: 0, failed: 0);
    try {
      while (_again) {
        _again = false;
        final (result, reached) = await _send();
        total += result;
        // No point carrying on; the next trigger tries again.
        if (!reached) break;
      }
    } finally {
      // Reset here, not after the future completes, so that no call can arrive
      // between the last pass and the reset and be left unsent.
      _running = null;
    }
    return total;
  }

  // Unsent progress, leaving out downloads the server no longer has.
  Map<int, PendingProgress> _waiting() => {
        for (final p in store.dirtyItems())
          if (downloads.findByIssueId(p.issueId)?.notOnServer != true)
            p.issueId: p,
      };

  /// One send of everything waiting. The flag is false if the server couldn't
  /// be talked to.
  Future<(SyncResult, bool)> _send() async {
    // Downloads are checked first: progress must never go to another comic.
    for (final issueId in _waiting().keys.toList()) {
      if (downloads.findByIssueId(issueId) == null ||
          _checkedRecently(issueId)) {
        continue;
      }
      if (!(await _compare(issueId)).reached) {
        return (
          SyncResult(pushed: 0, serverWon: 0, failed: _waiting().length),
          false,
        );
      }
    }
    // Read after the checks, so what was read during them goes too.
    final waiting = _waiting()
      ..removeWhere((issueId, _) =>
          downloads.findByIssueId(issueId) != null &&
          !_checkedRecently(issueId));
    if (waiting.isEmpty) {
      _stamp(DateTime.now().toUtc());
      return (SyncResult(pushed: 0, serverWon: 0, failed: 0), true);
    }

    final payload = {
      'items': waiting.values
          .map((p) => {
                'issue_id': p.issueId,
                'current_page': p.currentPage,
                'status': p.status,
                'updated_at': p.updatedAt.toIso8601String(),
              })
          .toList(),
    };

    final List<({int issueId, String outcome, int? page, String? status})> replies;
    try {
      final response = await api.syncProgress(payload);
      // Read the whole reply before acting on any of it.
      replies = [
        for (final r in (response['results'] as List).cast<Map<String, dynamic>>())
          (
            issueId: r['issue_id'] as int,
            outcome: r['outcome'] as String,
            page: r['current_page'] as int?,
            status: r['status'] as String?,
          ),
      ];
    } catch (_) {
      // Network or server failure, or a reply that isn't one — everything
      // stays unsent.
      return (SyncResult(pushed: 0, serverWon: 0, failed: waiting.length), false);
    }

    final now = DateTime.now().toUtc();
    var applied = 0, serverWon = 0, notFound = 0;
    for (final r in replies) {
      final sent = waiting[r.issueId];
      if (sent == null) continue;
      final download = downloads.findByIssueId(r.issueId);
      if (r.outcome == 'not_found') {
        notFound++;
        // A download keeps its place and stops being sent; without one there
        // is nothing left to keep.
        if (download != null) {
          downloads.update(download.withNotOnServer(true));
        } else {
          store.remove(r.issueId);
        }
        continue;
      }
      final unchanged = store.markSent(
        sent,
        syncedAt: now,
        serverPage: r.page,
        serverStatus: r.status,
      );
      // More was read while this was on its way: it goes in the next send.
      if (!unchanged) continue;
      // A streamed issue's queued progress isn't needed once it has gone.
      if (download == null) store.remove(r.issueId);
      if (r.outcome == 'server_kept') {
        serverWon++;
      } else {
        applied++;
      }
    }
    _stamp(now);
    return (SyncResult(pushed: applied, serverWon: serverWon, failed: notFound), true);
  }

  // How long a download found to be the same comic is sent without asking
  // again, so that reading doesn't fetch the issue at every page turn.
  static const checkedFor = Duration(seconds: 60);
  final _checked = <String, DateTime>{};

  String _checkKey(int issueId) => '${api.baseUrl}/$issueId';

  bool _checkedRecently(int issueId) {
    final at = _checked[_checkKey(issueId)];
    return at != null && DateTime.now().difference(at) < checkedFor;
  }

  /// Asks the server about a downloaded issue and brings its record up to date,
  /// including what follows it. Never throws.
  Future<IssueCheck> check(int issueId) async {
    final checked = await _compare(issueId);
    await _noteNext(issueId, checked);
    return checked;
  }

  // Notes on a download what follows it, if [checked] found it to be the same
  // comic. Never throws.
  Future<void> _noteNext(int issueId, IssueCheck checked) async {
    final server = checked.server;
    final download = downloads.findByIssueId(issueId);
    if (server == null ||
        download == null ||
        checked.change == IssueChange.differentComic) {
      return;
    }
    final noted = await withNextFrom(api, download, server);
    // Read again: the record may have changed while the answer was coming.
    final latest = downloads.findByIssueId(issueId);
    if (latest == null) return;
    downloads.update(latest.withNext(noted.nextIssueId, noted.nextNumber,
        checked: noted.nextChecked));
  }

  Future<IssueCheck> _compare(int issueId) async {
    final key = _checkKey(issueId);
    final Issue server;
    try {
      server = await api.getIssue(issueId);
    } on ApiException catch (e) {
      if (e.statusCode != 404) return const IssueCheck.unreached();
      _checked.remove(key);
      final download = downloads.findByIssueId(issueId);
      if (download != null) downloads.update(download.withNotOnServer(true));
      return const IssueCheck(notOnServer: true);
    } catch (_) {
      return const IssueCheck.unreached();
    }
    // Read now: it may have been removed while the answer was coming.
    final download = downloads.findByIssueId(issueId);
    if (download == null) return IssueCheck(server: server);
    final change = compareWithServer(download, server);
    if (change == IssueChange.differentComic) {
      _checked.remove(key);
      downloads.update(download.withNotOnServer(false));
    } else {
      _checked[key] = DateTime.now();
      downloads.update(download.updatedFrom(server, change));
    }
    return IssueCheck(change: change, server: server);
  }

  /// The check made when a download is opened: unsent progress goes first, and
  /// otherwise the server's progress is saved here.
  Future<IssueCheck> openCheck(int issueId) async {
    final before = store.find(issueId);
    final checked = await _compare(issueId);
    final server = checked.server;
    if (server == null || checked.change == IssueChange.differentComic) {
      return checked;
    }
    final held = store.find(issueId);
    if (held != null && held.isDirty) {
      await syncNow();
    } else if (held?.updatedAt == before?.updatedAt) {
      // Unchanged since the question was asked. If something has been read and
      // sent since, this answer is older than that.
      store.saveFromServer(issueId,
          currentPage: server.currentPage, status: server.readStatus);
    }
    // Not waited for: opening only needs the place.
    unawaited(_noteNext(issueId, checked));
    return checked;
  }

  /// What to offer after a downloaded issue: the server's answer if it comes
  /// within [limit], otherwise what is saved on the device.
  Future<NextStep> nextAfter(int issueId,
      {Duration limit = const Duration(seconds: 2)}) async {
    Issue? answer;
    Future<void> ask() async {
      final checked = await _compare(issueId);
      if (checked.change == IssueChange.differentComic) return;
      answer = checked.server;
      await _noteNext(issueId, checked);
    }

    await ask().timeout(limit, onTimeout: () {});
    final download = downloads.findByIssueId(issueId);
    if (download == null) return const NoNext();
    final server = answer;
    if (server == null) return nextFromDownloads(download, downloads.list());

    final nextId = server.nextIssueId;
    if (nextId == null) return const NoNext();
    // The number is missing if it couldn't be asked for in time.
    return OfferIssue(nextId, server.series,
        download.nextIssueId == nextId ? download.nextNumber : null);
  }

  /// Checks every download, one at a time, while the server answers.
  Future<void> refreshDownloads() async {
    for (final download in downloads.list()) {
      if (!(await check(download.issueId)).reached) return;
    }
  }

  Future<void>? _refreshing;

  /// What the app does when it loads and when it comes back to the front.
  Future<void> syncAndRefresh() => _refreshing ??= _syncAndRefresh();

  Future<void> _syncAndRefresh() async {
    try {
      await syncNow();
      await refreshDownloads();
    } finally {
      _refreshing = null;
    }
  }

  /// Replaces a download with the server's current copy. Progress is discarded,
  /// if asked, only once the new copy has arrived.
  Future<void> redownload(int issueId, {required bool discardProgress}) async {
    final server = await api.getIssue(issueId);
    await downloads.download(
      issueId,
      series: server.series,
      number: server.number,
      title: server.title,
    );
    if (discardProgress) store.remove(issueId);
  }

  /// Removes a download together with its progress, sent or not.
  Future<void> discard(int issueId) async {
    store.remove(issueId);
    await downloads.delete(issueId);
  }

  void _stamp(DateTime when) =>
      settings.prefs.setString(_lastSyncedKey, when.toIso8601String());

  /// A page turned in a streamed issue: posted at once, and queued with the
  /// time it was read if that fails.
  Future<void> postStreamed(int issueId,
      {required int currentPage, String? status}) async {
    final readAt = DateTime.now().toUtc();
    try {
      await api.updateProgress(issueId, currentPage: currentPage, status: status);
    } catch (_) {
      store.recordProgress(
        issueId,
        currentPage: currentPage,
        status: status ?? 'reading',
        readAt: readAt,
      );
    }
  }

  /// Marks an issue read or unread on the server and, if it took that, matches
  /// what is saved here.
  Future<bool> mark(int issueId, {required bool read}) async {
    final marked =
        read ? await api.markRead(issueId) : await api.markUnread(issueId);
    if (!marked) return false;
    if (downloads.findByIssueId(issueId) != null) {
      // The server starts a marked issue from the first page.
      store.saveFromServer(issueId,
          currentPage: 0, status: read ? 'read' : 'unread');
    } else {
      store.remove(issueId);
    }
    return true;
  }
}
