// Asking the server which of its comics the files on this device are, and
// keeping what it says (v2.8 Item 4). The page shows what is kept. A matched
// file is linked to its issue and takes its place from the server (v2.8 Item 5).
import 'dart:convert';
import 'dart:math' as math;

import '../models/downloaded_issue.dart';
import '../models/local_file.dart';
import '../models/server_details.dart';
import 'api_service.dart';
import 'download_service.dart';
import 'issue_check.dart';
import 'local_files.dart';
import 'match_store.dart';
import 'matched_copies.dart';
import 'settings_service.dart';
import 'sync_store.dart';
import 'error_log.dart';

class MatchService {
  MatchService({
    required this.api,
    required this.settings,
    required this.downloads,
    required this.syncStore,
    required this.local,
    required this.matches,
    this.copies,
  });

  final ApiService api;
  final SettingsService settings;
  final DownloadService downloads;
  final SyncStore syncStore;
  final LocalFilesService local;
  final MatchStore matches;
  final MatchedCopies? copies;

  /// The most the server takes in one call.
  static const batchSize = 500;

  Future<bool>? _running;
  // The pass still to be made: null if none, true for everything.
  bool? _waiting;

  /// Drops what was saved if it came from another server, which can give the
  /// same ids to other comics. True if there was something to drop.
  Future<bool> forgetIfServerChanged() async {
    final server = settings.serverUrl;
    final previous = settings.matchServer;
    if (previous == server) return false;
    try {
      await matches.forgetAnswers();
    } catch (e) {
      ErrorLog.warn('match', "Couldn't forget the server's answers after the address changed", e);
      return false;
    }
    // The links go with the answers, and their places stay on the device.
    await copies?.reconcile();
    settings.matchServer = server;
    settings.matchCheckedAt = null;
    return previous != null;
  }

  /// Asks about every listed file and download. True if what is saved changed.
  /// Never throws.
  Future<bool> checkAll() => _ask(all: true);

  /// Asks about those with no answer or details yet. True if what is saved
  /// changed. Never throws.
  Future<bool> checkNew() => _ask(all: false);

  // One check runs at a time: a call made while one is running gets the same
  // result, and a further pass is made for it.
  Future<bool> _ask({required bool all}) {
    _waiting = all || (_waiting ?? false);
    return _running ??= _drain();
  }

  Future<bool> _drain() async {
    var changed = false;
    try {
      while (_waiting != null) {
        final all = _waiting!;
        _waiting = null;
        final (passChanged, carryOn) = await _pass(all);
        changed |= passChanged;
        // No server: the next trigger tries again.
        if (!carryOn) break;
      }
    } finally {
      _waiting = null;
      _running = null;
    }
    return changed;
  }

  // Returns whether anything changed, and whether a further pass is worth
  // making.
  Future<(bool, bool)> _pass(bool all) async {
    // With no server set, nothing is asked (v2.17 Item 6).
    if (!api.hasServer) return (false, false);
    var changed = false;
    try {
      await forgetIfServerChanged();
      final files = await local.list();
      // Two copies of a comic share a fingerprint, so each is asked once.
      final prints = {
        for (final f in files)
          if (f.fingerprint case final print?
              when !f.isDownload &&
                  (all || f.status == LocalStatus.notChecked ||
                      (f.status == LocalStatus.serverAndDevice &&
                          f.server == null)))
            print,
      }.toList();
      // A download the server hasn't got isn't asked about: opening the app
      // finds out whether it has it again.
      final ids = [
        for (final f in files)
          if (f.issueId case final id?
              when f.status == LocalStatus.serverAndDevice &&
                  (all || f.server == null))
            id,
      ];

      var p = 0, i = 0;
      while (p < prints.length || i < ids.length) {
        final somePrints =
            prints.sublist(p, math.min(p + batchSize, prints.length));
        final someIds = ids.sublist(
            i, math.min(i + batchSize - somePrints.length, ids.length));
        p += somePrints.length;
        i += someIds.length;

        final server = api.baseUrl;
        // When each saved place was dated as the question was sent.
        final before = {
          for (final MapEntry(key: id, value: record)
              in syncStore.all().entries)
            id: record.updatedAt,
        };
        final MatchReply reply;
        try {
          reply = await api.match(fingerprints: somePrints, issueIds: someIds);
        } catch (e) {
          ErrorLog.warn('match', "Couldn't ask the server which of this device's comics it has", e);
          // A pass asked for since the address changed is still worth making.
          return (changed, api.baseUrl != server);
        }
        // An answer from the old server says nothing about the new one.
        if (api.baseUrl != server) return (changed, true);
        changed |= await _keep(reply, somePrints, someIds, before);
      }
      return (changed, true);
    } catch (e, stack) {
      ErrorLog.error('match', "A check of this device's comics against the server failed", e, stack);
      return (changed, false);
    }
  }

  // Saves one reply. [before] holds when each saved place was dated as the
  // question was sent.
  Future<bool> _keep(MatchReply reply, List<String> asked, List<int> askedIds,
      Map<int, DateTime> before) async {
    final answers = <String, FileAnswer>{};
    final unanswered = <String>[];
    for (final print in asked) {
      final id = reply.files[print];
      if (id != null) {
        answers[print] = FileAnswer(id);
      } else if (reply.complete) {
        answers[print] = const FileAnswer(null);
      } else {
        // It may yet be one the server hasn't fingerprinted.
        unanswered.add(print);
      }
    }

    final byId = {for (final issue in reply.issues) issue.issueId: issue};
    // The downloads whose id is still the comic that was downloaded.
    final same = <int, (DownloadedIssue, ServerDetails)>{};
    for (final id in askedIds) {
      final download = downloads.findByIssueId(id);
      final issue = byId[id];
      if (download == null || issue == null || !download.isOnServer) continue;
      if (isAnotherComic(download, issue)) continue;
      same[id] = (download, issue);
    }

    final wanted = {...reply.files.values, ...same.keys};
    final issues = [
      for (final issue in reply.issues)
        if (wanted.contains(issue.issueId)) issue,
    ];

    final savedAnswers = await matches.fileAnswers();
    final savedIssues = await matches.serverIssues();
    var changed = unanswered.any(savedAnswers.containsKey) ||
        answers.entries.any((e) =>
            !savedAnswers.containsKey(e.key) ||
            savedAnswers[e.key]!.issueId != e.value.issueId) ||
        issues.any((i) =>
            jsonEncode(i.toJson()) !=
            jsonEncode(savedIssues[i.issueId]?.toJson()));

    await matches.saveAnswers(
        files: answers, unanswered: unanswered, issues: issues);
    settings.matchCheckedAt = DateTime.now().toUtc();

    // The files just matched are linked, and links the reply disagrees with
    // are broken.
    final matched = {
      for (final print in asked)
        print: ?byId[reply.files[print]],
    };
    final copies = this.copies;
    if (copies != null) {
      changed |= await copies.linkAll(matched);
      changed |= await copies.reconcile();
    }

    // Read once, and nothing is waited for from here: there may be a thousand
    // matched files.
    final records = syncStore.all();
    for (final MapEntry(key: id, value: (download, issue)) in same.entries) {
      changed |= _takePlace(issue, records[id], before[id],
          untimed: download.downloadedAt);
    }
    if (copies != null) {
      final links = copies.links.all();
      for (final MapEntry(key: print, value: issue) in matched.entries) {
        final id = issue.issueId;
        // A download's place is dealt with above.
        if (links[id]?.fingerprint != print ||
            downloads.findByIssueId(id) != null) {
          continue;
        }
        changed |= _takePlace(issue, records[id], before[id],
            untimed: MatchedCopies.untimed);
      }
    }
    return changed;
  }

  // Keeps the server's place for an issue held on this device, unless the record
  // [held] is newer than the question or waiting to be sent. [untimed] dates a
  // place the server can't date, when nothing is held. True if the place
  // changed.
  bool _takePlace(
      ServerDetails issue, PendingProgress? held, DateTime? before,
      {required DateTime untimed}) {
    if (held?.updatedAt != before || (held?.isDirty ?? false)) return false;
    if (held == null) {
      // Never read anywhere: there is no place to keep.
      if (issue.readStatus == 'unread' && issue.currentPage == 0) return false;
    } else if (held.currentPage == issue.currentPage &&
        held.status == issue.readStatus) {
      return false;
    }
    syncStore.saveFromServer(issue.issueId,
        currentPage: issue.currentPage,
        status: issue.readStatus,
        // Without a time from the server, it mustn't look just read.
        readAt: issue.lastReadAt ?? held?.updatedAt ?? untimed);
    return true;
  }
}
