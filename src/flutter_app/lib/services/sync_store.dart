import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/downloaded_issue.dart';

// Per-issue pending-sync record for a downloaded, offline-read comic.
// Dirty (needs pushing to the server) whenever updatedAt is newer than
// syncedAt (or syncedAt is null, meaning never synced).
class PendingProgress {
  final int issueId;
  int currentPage;
  String status;
  DateTime updatedAt;
  DateTime? syncedAt;
  /// Set while this is waiting to be sent for a download since deleted: what
  /// was downloaded, so that the server can be asked whether it still has that
  /// comic under the id (BUG-071). Anything recorded afterwards drops it.
  final DownloadedIssue? removed;

  PendingProgress({
    required this.issueId,
    required this.currentPage,
    required this.status,
    required this.updatedAt,
    this.syncedAt,
    this.removed,
  });

  bool get isDirty => syncedAt == null || updatedAt.isAfter(syncedAt!);

  Map<String, dynamic> toJson() => {
        'issueId': issueId,
        'currentPage': currentPage,
        'status': status,
        'updatedAt': updatedAt.toIso8601String(),
        'syncedAt': syncedAt?.toIso8601String(),
        // Left out unless set, so the stored format of other records holds.
        'removed': ?removed?.toJson(),
      };

  factory PendingProgress.fromJson(Map<String, dynamic> j) => PendingProgress(
        issueId: j['issueId'] as int,
        currentPage: j['currentPage'] as int,
        status: j['status'] as String,
        updatedAt: DateTime.parse(j['updatedAt'] as String),
        syncedAt: j['syncedAt'] != null ? DateTime.parse(j['syncedAt'] as String) : null,
        removed: j['removed'] != null
            ? DownloadedIssue.fromJson(j['removed'] as Map<String, dynamic>)
            : null,
      );
}

class SyncStore {
  final SharedPreferences _prefs;
  SyncStore(this._prefs);

  static const _key = 'pending_progress';

  Map<int, PendingProgress> _load() {
    final raw = _prefs.getStringList(_key) ?? [];
    final list = raw.map((s) => PendingProgress.fromJson(jsonDecode(s) as Map<String, dynamic>));
    return {for (final p in list) p.issueId: p};
  }

  void _saveAll(Map<int, PendingProgress> map) {
    _prefs.setStringList(_key, map.values.map((p) => jsonEncode(p.toJson())).toList());
  }

  PendingProgress? find(int issueId) => _load()[issueId];

  /// Every record, by issue id.
  Map<int, PendingProgress> all() => _load();

  // Called on every page turn / status change for a DOWNLOADED issue, and for
  // a streamed one whose post failed. Times are in UTC — see
  // backend/routers/sync.py's _parse_client_ts docstring for why local time
  // here would silently corrupt the last-write-wins comparison.
  //
  // [readAt] is only given for a reading queued after the fact: it is dropped
  // if something newer is already held, and otherwise counts as unsent.
  void recordProgress(
    int issueId, {
    required int currentPage,
    required String status,
    DateTime? readAt,
  }) {
    final map = _load();
    final held = map[issueId];
    if (readAt != null && held != null && held.updatedAt.isAfter(readAt)) return;
    map[issueId] = PendingProgress(
      issueId: issueId,
      currentPage: currentPage,
      status: status,
      updatedAt: readAt ?? DateTime.now().toUtc(),
      syncedAt: readAt != null ? null : held?.syncedAt,
    );
    _saveAll(map);
  }

  /// Keeps progress that came from the server: nothing about it needs sending.
  /// [readAt] is when it was read there, if known; it dates the record, but
  /// never later than now, or reading done next would seem older than it.
  void saveFromServer(int issueId,
      {required int currentPage, required String status, DateTime? readAt}) {
    final now = DateTime.now().toUtc();
    final map = _load();
    map[issueId] = PendingProgress(
      issueId: issueId,
      currentPage: currentPage,
      status: status,
      updatedAt:
          readAt != null && readAt.isBefore(now) ? readAt.toUtc() : now,
      syncedAt: now,
    );
    _saveAll(map);
  }

  List<PendingProgress> dirtyItems() => _load().values.where((p) => p.isDirty).toList();

  /// Applies the server's reply to the record as it was [sent]. Returns false,
  /// changing nothing, if more has been read since: that is still to be sent
  /// (BUG-060).
  bool markSent(
    PendingProgress sent, {
    required DateTime syncedAt,
    int? serverPage,
    String? serverStatus,
  }) {
    final map = _load();
    final held = map[sent.issueId];
    if (held == null ||
        !held.updatedAt.isAtSameMomentAs(sent.updatedAt) ||
        held.currentPage != sent.currentPage ||
        held.status != sent.status) {
      return false;
    }
    map[sent.issueId] = PendingProgress(
      issueId: sent.issueId,
      currentPage: serverPage ?? held.currentPage,
      status: serverStatus ?? held.status,
      updatedAt: held.updatedAt,
      syncedAt: syncedAt,
    );
    _saveAll(map);
    return true;
  }

  void remove(int issueId) {
    final map = _load();
    if (map.remove(issueId) != null) _saveAll(map);
  }

  /// Called when [download] has been deleted: progress already sent goes with
  /// it, and unsent progress stays, noting whose it is.
  void keepForSending(DownloadedIssue download) {
    final map = _load();
    final held = map[download.issueId];
    if (held == null) return;
    if (!held.isDirty) {
      map.remove(download.issueId);
    } else {
      map[download.issueId] = PendingProgress(
        issueId: held.issueId,
        currentPage: held.currentPage,
        status: held.status,
        updatedAt: held.updatedAt,
        syncedAt: held.syncedAt,
        removed: download,
      );
    }
    _saveAll(map);
  }
}
