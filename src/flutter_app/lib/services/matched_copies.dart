// Which server issue each matched file on this device is (v2.8 Item 5), and
// what becomes of a download moved out of the app (v2.8 Item 6).
//
// While a file is linked to an issue, the issue's sync record is its place, as
// for a download. Making a link queues the place saved on the device; breaking
// one copies the record back there. Progress must never reach another comic, so
// the server is asked to confirm a link before anything is sent for it.
import 'dart:async';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../models/downloaded_issue.dart';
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
    required this.settings,
    required this.syncStore,
    required this.downloads,
    required this.library,
    required this.files,
    required this.matches,
  }) : links = MatchedLinks(settings.prefs);

  final ApiService api;
  final SettingsService settings;
  final SyncStore syncStore;
  final DownloadService downloads;
  final DeviceLibrary library;
  final FileCatalogue files;
  final MatchStore matches;
  final MatchedLinks links;

  /// Dates a place saved on the device with no time, so that the server's wins
  /// if the comic has been read there.
  static final untimed = DateTime.utc(1970);

  /// How long a move waits for the server to say which comic a download is.
  static const askWait = Duration(seconds: 2);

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

  /// Takes [download] off the download list: the file at [location], called
  /// [name], whose pages give [fingerprint], is now its copy. The app's own file
  /// is left to the caller. Its place carries on as the issue's if the server
  /// has said which comic this is, being asked now, for up to [wait], if it
  /// never has been; otherwise it stays on the device with the file, and nothing
  /// of it is sent. Throws, leaving the download as it was, if it has changed
  /// meanwhile or the place can't be saved.
  Future<void> adopt(
    DownloadedIssue download, {
    required String fingerprint,
    required String location,
    required String name,
    Duration wait = askWait,
  }) =>
      _inTurn(() async {
        final id = download.issueId;
        // As it is now: throws if it is no longer the download that was copied.
        DownloadedIssue held() {
          final now = downloads.findByIssueId(id);
          if (now == null || now.downloadedAt != download.downloadedAt) {
            throw StateError('The download has changed');
          }
          return now;
        }

        if (held().isOnServer && await matches.serverIssue(id) == null) {
          await _askAbout(id, fingerprint, wait);
        }
        final issue = await matches.serverIssue(id);
        final answer = await matches.fileAnswer(fingerprint);
        bool linkable() =>
            issue != null &&
            !_blocked(id, issue) &&
            (answer == null || answer.issueId == id) &&
            links.find(id) == null &&
            links.forFingerprint(fingerprint) == null;

        held();
        if (linkable()) {
          await matches.saveAnswers(files: {fingerprint: FileAnswer(id)});
          final now = held();
          if (linkable()) {
            // No waiting from here: the issue must never be seen with neither
            // its download nor its link.
            _queueOldPlace(now);
            links.put(MatchedIssue(
              issueId: id,
              fingerprint: fingerprint,
              series: issue!.series,
              number: issue.number,
              volume: now.volume,
              nextIssueId: now.nextIssueId,
              nextNumber: now.nextNumber,
              nextChecked: now.nextChecked,
            ));
            _dropDownload(now);
            return;
          }
          if (answer == null) {
            await matches.saveAnswers(unanswered: [fingerprint]);
          }
        }

        var record = syncStore.find(id);
        while (true) {
          await _keepOnFile(held(), record,
              fingerprint: fingerprint, location: location, name: name);
          // More may have come while that was saving.
          final latest = syncStore.find(id);
          if (latest?.updatedAt == record?.updatedAt) break;
          record = latest;
        }
        final now = held();
        _dropDownload(now);
        // Left behind, it would be sent to whatever has the id now.
        if (links.find(id) == null) syncStore.remove(id);
      });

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

  // The comics listed on this device, whatever is known of them. A CBR only has
  // details once the app has read it (v2.9 Item 4).
  Future<List<({String location, String name})>> _listed() async => [
        for (final folder in await files.folders())
          for (final f in await files.folderFiles(folder.tree))
            if (const {'.cbz', '.cbr'}
                .contains(p.extension(f.name).toLowerCase()))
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

  // Saves what the server says now about a download and its file. Nothing is
  // saved if it can't say in time.
  Future<void> _askAbout(int issueId, String fingerprint, Duration wait) async {
    final server = api.baseUrl;
    final MatchReply reply;
    try {
      reply = await api.match(
          fingerprints: [fingerprint], issueIds: [issueId]).timeout(wait);
    } catch (_) {
      return;
    }
    // An answer from the old server says nothing about the new one.
    if (api.baseUrl != server) return;
    final found = reply.files[fingerprint];
    await matches.saveAnswers(
      files: {
        if (found != null || reply.complete) fingerprint: FileAnswer(found),
      },
      // Never what is said of another comic that now has the download's id.
      issues: [
        for (final issue in reply.issues)
          if (issue.issueId == issueId
              ? !_blocked(issueId, issue)
              : issue.issueId == found)
            issue,
      ],
    );
  }

  void _dropDownload(DownloadedIssue download) {
    downloads.forget(download.issueId);
    settings.removeLocalProgress(download.localFilePath);
  }

  // A download's place saved by path, before there were sync records.
  ({int page, String status})? _oldPlace(DownloadedIssue download) {
    final old = settings.getLocalProgress(download.localFilePath);
    if (old == null || old.currentPage == 0) return null;
    return (
      page: old.currentPage,
      status: old.currentPage >= old.totalPages - 1 ? 'read' : 'reading',
    );
  }

  // Such a place goes with the link, for the server's to win if it has one.
  void _queueOldPlace(DownloadedIssue download) {
    final old = _oldPlace(download);
    if (old == null || syncStore.find(download.issueId) != null) return;
    syncStore.recordProgress(download.issueId,
        currentPage: old.page, status: old.status, readAt: untimed);
  }

  // Saves a download's place with the file it has become, unless the file has a
  // newer one.
  Future<void> _keepOnFile(
    DownloadedIssue download,
    PendingProgress? record, {
    required String fingerprint,
    required String location,
    required String name,
  }) async {
    final old = record == null ? _oldPlace(download) : null;
    final page = record?.currentPage ?? old?.page;
    final status = record?.status ?? old?.status;
    if (page == null || status == null) return;
    // A place only taken from the server isn't reading.
    final readAt = record == null ||
            (!record.isDirty && status == 'unread' && page == 0)
        ? null
        : record.updatedAt;
    final comic = await library.find(fingerprint);
    if (comic != null &&
        (readAt == null || (comic.lastReadAt?.isAfter(readAt) ?? false))) {
      return;
    }
    await library.save((comic ??
            DeviceComic(
              fingerprint: fingerprint,
              name: name,
              location: location,
              pageCount: download.pageCount,
              currentPage: 0,
              status: 'unread',
            ))
        .copyWith(currentPage: page, status: status, lastReadAt: readAt));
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
