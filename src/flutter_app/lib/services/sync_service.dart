import 'api_service.dart';
import 'download_service.dart';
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

// The one place reading progress leaves the device: the queue of unsent
// progress (SyncStore), a streamed issue's page turns, and marking read or
// unread. What the server replies is reconciled here.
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

  /// One send of everything waiting. The flag is false if the server couldn't
  /// be talked to.
  Future<(SyncResult, bool)> _send() async {
    final waiting = {
      for (final p in store.dirtyItems())
        if (downloads.findByIssueId(p.issueId)?.notOnServer != true) p.issueId: p,
    };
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
