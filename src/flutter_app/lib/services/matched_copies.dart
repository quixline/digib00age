// Which server issue each matched file on this device is (v2.8 Item 5).
//
// While a file is linked to an issue, the issue's sync record is its place, as
// for a download. Making a link queues the place saved on the device; breaking
// one copies the record back there. Progress must never reach another comic, so
// the server is asked to confirm a link before anything is sent for it.
import 'dart:async';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../models/matched_issue.dart';
import '../models/server_details.dart';
import 'api_service.dart';
import 'device_library.dart';
import 'download_service.dart';
import 'file_catalogue.dart';
import 'issue_check.dart';
import 'match_store.dart';
import 'matched_links.dart';
import 'settings_service.dart';
import 'sync_store.dart';

class MatchedCopies {
  MatchedCopies({
    required this.api,
    required SettingsService settings,
    required this.syncStore,
    required this.downloads,
    required this.library,
    required this.files,
    required this.matches,
  }) : links = MatchedLinks(settings.prefs);

  final ApiService api;
  final SyncStore syncStore;
  final DownloadService downloads;
  final DeviceLibrary library;
  final FileCatalogue files;
  final MatchStore matches;
  final MatchedLinks links;

  /// Dates a place saved on the device with no time, so that the server's wins
  /// if the comic has been read there.
  static final untimed = DateTime.utc(1970);

  /// The most the server takes in one call.
  static const _batchSize = 500;

  // Done when the change last begun is; null while none is under way.
  Future<void>? _last;

  // Changes run one at a time.
  Future<T> _inTurn<T>(Future<T> Function() change) async {
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    try {
      if (before != null) await before;
      return await change();
    } finally {
      if (identical(_last, done.future)) _last = null;
      done.complete();
    }
  }

  /// Links the file with [fingerprint] to [issue]. True if the place saved on
  /// the device was queued for the server. Never throws.
  Future<bool> link(String fingerprint, ServerDetails issue) =>
      linkAll({fingerprint: issue});

  /// [link] for many files at once, by fingerprint. Never throws.
  Future<bool> linkAll(Map<String, ServerDetails> found) =>
      _inTurn(() => _link(found));

  /// Breaks the link of [issueId], keeping the place on the device. Never
  /// throws.
  Future<void> unlink(int issueId) => _inTurn(() => _unlink(issueId));

  /// Brings the links into line with the server's saved answers. True if any
  /// changed. Never throws.
  Future<bool> reconcile() => _inTurn(() async {
        try {
          final answers = await matches.fileAnswers();
          final issues = await matches.serverIssues();
          var changed = false;
          for (final link in links.all().values) {
            if (answers[link.fingerprint]?.issueId != link.issueId ||
                _blocked(link.issueId, issues[link.issueId])) {
              changed |= await _unlink(link.issueId);
            }
          }
          final held = links.all();
          final ids = held.keys.toSet();
          final prints = {for (final l in held.values) l.fingerprint};
          final found = <String, ServerDetails>{};
          for (final MapEntry(key: fingerprint, value: answer)
              in answers.entries) {
            final issue = issues[answer.issueId];
            if (issue == null ||
                _blocked(issue.issueId, issue) ||
                prints.contains(fingerprint) ||
                !ids.add(issue.issueId)) {
              continue;
            }
            found[fingerprint] = issue;
          }
          if (found.isNotEmpty) {
            final before = links.all().length;
            await _link(found);
            changed |= links.all().length != before;
          }
          return changed;
        } catch (_) {
          return false;
        }
      });

  /// Asks the server whether the files linked to [issueIds] are still those
  /// issues, and returns the ids it agrees about. A link it says is wrong is
  /// broken; nothing changes if it can't say. Never throws.
  Future<Set<int>> confirm(Iterable<int> issueIds) async {
    final held = links.all();
    final asked = [for (final id in issueIds) ?held[id]];
    final confirmed = <int>{};
    final server = api.baseUrl;
    for (var at = 0; at < asked.length; at += _batchSize) {
      final some =
          asked.sublist(at, math.min(at + _batchSize, asked.length));
      final MatchReply reply;
      try {
        reply = await api
            .match(fingerprints: [for (final l in some) l.fingerprint]);
      } catch (_) {
        break;
      }
      // An answer from the old server says nothing about the new one.
      if (api.baseUrl != server) return {};
      final wrong = <MatchedIssue, int?>{};
      for (final link in some) {
        final found = reply.files[link.fingerprint];
        if (found == link.issueId) {
          confirmed.add(link.issueId);
        } else if (found != null || reply.complete) {
          wrong[link] = found;
        }
      }
      if (wrong.isNotEmpty) await _inTurn(() => _correct(wrong, reply));
    }
    return confirmed;
  }

  /// The listed files with [fingerprint]: those in added folders, then those
  /// opened on their own. Never throws.
  Future<List<({String location, String name})>> locations(
      String fingerprint) async {
    try {
      final details = await files.allDetails();
      return [
        for (final file in await _listed())
          if (details[file.location]?.fingerprint == fingerprint) file,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// The links with a listed file. Never throws.
  Future<List<MatchedIssue>> onDevice() async {
    try {
      final details = await files.allDetails();
      final present = {
        for (final file in await _listed())
          details[file.location]?.fingerprint,
      };
      return [
        for (final link in links.all().values)
          if (present.contains(link.fingerprint)) link,
      ];
    } catch (_) {
      return const [];
    }
  }

  // The comics listed on this device, whatever is known of them. CBR can't be
  // read yet.
  Future<List<({String location, String name})>> _listed() async => [
        for (final folder in await files.folders())
          for (final f in await files.folderFiles(folder.tree))
            if (p.extension(f.name).toLowerCase() == '.cbz')
              (location: f.location, name: f.name),
        for (final f in await files.opened())
          (location: f.location, name: f.name),
      ];

  // A download of the issue that no longer matches the server keeps its record
  // to itself, whether or not it has been marked as such yet.
  bool _blocked(int issueId, [ServerDetails? issue]) {
    final download = downloads.findByIssueId(issueId);
    return download != null &&
        (!download.isOnServer ||
            (issue != null && isAnotherComic(download, issue)));
  }

  Future<bool> _link(Map<String, ServerDetails> found) async {
    try {
      // Whatever holds an issue or a file wanted here goes first.
      for (final MapEntry(key: fingerprint, value: issue) in found.entries) {
        final existing = links.find(issue.issueId);
        if (existing?.fingerprint == fingerprint ||
            _blocked(issue.issueId, issue)) {
          continue;
        }
        if (existing != null) await _unlink(issue.issueId);
        final other = links.forFingerprint(fingerprint);
        if (other != null) await _unlink(other.issueId);
      }
      final comics = await library.all();

      // No waiting from here on: a record must never be seen without its link.
      final held = links.all();
      final prints = {for (final l in held.values) l.fingerprint};
      final changed = <MatchedIssue>[];
      var queued = false;
      for (final MapEntry(key: fingerprint, value: issue) in found.entries) {
        final id = issue.issueId;
        final existing = held[id];
        if (existing?.fingerprint == fingerprint) {
          final renamed = existing!
              .relabelled(series: issue.series, number: issue.number);
          if (renamed.series != existing.series ||
              renamed.number != existing.number) {
            changed.add(renamed);
          }
          continue;
        }
        // Still held if it couldn't be freed above.
        if (_blocked(id, issue) ||
            existing != null ||
            prints.contains(fingerprint)) {
          continue;
        }
        final comic = comics[fingerprint];
        if (comic != null) queued |= _queue(id, comic);
        final link = MatchedIssue(
            issueId: id,
            fingerprint: fingerprint,
            series: issue.series,
            number: issue.number);
        held[id] = link;
        prints.add(fingerprint);
        changed.add(link);
      }
      links.putAll(changed);
      return queued;
    } catch (_) {
      return false;
    }
  }

  // Queues the place saved on the device, unless something newer is held. A file
  // never read has none.
  bool _queue(int issueId, DeviceComic comic) {
    if (comic.lastReadAt == null &&
        comic.currentPage == 0 &&
        comic.status == 'unread') {
      return false;
    }
    final readAt = comic.lastReadAt ?? untimed;
    final record = syncStore.find(issueId);
    if (record != null && record.updatedAt.isAfter(readAt)) return false;
    syncStore.recordProgress(issueId,
        currentPage: comic.currentPage, status: comic.status, readAt: readAt);
    return true;
  }

  // True if the link has gone. It stays if the place couldn't be saved.
  Future<bool> _unlink(int issueId) async {
    final link = links.find(issueId);
    if (link == null) return false;
    final download = downloads.findByIssueId(issueId);
    // Beside a download that no longer matches, the record isn't this file's.
    if (download == null || download.isOnServer) {
      try {
        var record = syncStore.find(issueId);
        while (record != null) {
          await _keepPlace(link, record);
          // More may have been read while that was saving.
          final latest = syncStore.find(issueId);
          if (latest?.updatedAt == record.updatedAt) break;
          record = latest;
        }
      } catch (_) {
        return false;
      }
      if (download == null) syncStore.remove(issueId);
    }
    links.remove(issueId);
    return true;
  }

  Future<void> _keepPlace(MatchedIssue link, PendingProgress record) async {
    final comic =
        await library.find(link.fingerprint) ?? await _newComic(link);
    // A file nothing is known of has nowhere to keep it.
    if (comic == null) return;
    // A place only taken from the server isn't reading.
    final untouched = record.status == 'unread' && record.currentPage == 0;
    await library.save(comic.copyWith(
      currentPage: record.currentPage,
      status: record.status,
      lastReadAt: record.isDirty || !untouched ? record.updatedAt : null,
    ));
  }

  Future<DeviceComic?> _newComic(MatchedIssue link) async {
    final known = (await files.allDetails())
        .values
        .where((d) =>
            d.fingerprint == link.fingerprint && d.pageCount != null)
        .firstOrNull;
    if (known == null) return null;
    final number = link.number;
    return DeviceComic(
      fingerprint: link.fingerprint,
      name: number == null ? link.series : '${link.series} #$number',
      location: known.location,
      pageCount: known.pageCount!,
      currentPage: 0,
      status: 'unread',
    );
  }

  // Acts on a reply that disagreed with some links.
  Future<void> _correct(
      Map<MatchedIssue, int?> wrong, MatchReply reply) async {
    final byId = {for (final issue in reply.issues) issue.issueId: issue};
    try {
      await matches.saveAnswers(
        files: {
          for (final MapEntry(key: link, value: found) in wrong.entries)
            link.fingerprint: FileAnswer(found),
        },
        issues: [for (final id in wrong.values) ?byId[id]],
      );
    } catch (_) {
      // The next check saves them.
    }
    final moved = <String, ServerDetails>{};
    for (final MapEntry(key: link, value: found) in wrong.entries) {
      // Another change may have got there first.
      if (links.find(link.issueId)?.fingerprint != link.fingerprint) continue;
      if (!await _unlink(link.issueId)) continue;
      final issue = byId[found];
      if (issue != null) moved[link.fingerprint] = issue;
    }
    if (moved.isNotEmpty) await _link(moved);
  }
}
