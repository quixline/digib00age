import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/downloaded_issue.dart';
import '../models/issue.dart';
import 'api_service.dart';
import 'archive_listing.dart';
import 'issue_check.dart';
import 'local_cbz_service.dart';
import 'matched_links.dart';
import 'settings_service.dart';
import 'sync_store.dart';
import 'error_log.dart';
import 'issue_pages.dart';

// Manages the set of comics fetched from the server for offline reading —
// the download HTTP call, the local manifest, and deletion. Distinct from
// LocalCbzService, which just reads bytes from whatever archive path it's
// given (arbitrary picked file or a download managed here, it doesn't care).
class DownloadService {
  final ApiService api;
  final SettingsService settings;
  final LocalCbzService localCbz;

  DownloadService(this.api, this.settings, this.localCbz);

  /// Where the server's page of each download is kept, to be shown offline
  /// (v2.18 Item 6).
  IssuePageStore? pages;

  static const _manifestKey = 'downloaded_issues';

  /// Deletes what a run cut short left in the downloads folder (v2.17 Item 7):
  /// a download that hadn't arrived, and a file no download is listed with,
  /// such as one moved into a folder just before the app was stopped. Run
  /// before anything is downloaded. [folder] is for tests. Never throws.
  static Future<void> deleteLeftovers(SettingsService settings,
      {Directory? folder}) async {
    try {
      final downloads = folder ??
          Directory(p.join(
              (await getApplicationDocumentsDirectory()).path, 'downloads'));
      if (!await downloads.exists()) return;
      // By name, so that a download listed under another form of the same
      // path is kept.
      final listed = {
        for (final d in listIn(settings)) p.basename(d.localFilePath)
      };
      await for (final entry in downloads.list(followLinks: false)) {
        if (entry is! File || listed.contains(p.basename(entry.path))) continue;
        try {
          await entry.delete();
          ErrorLog.info('download', 'Deleted a file left in the downloads folder');
        } catch (_) {}
      }
    } catch (e) {
      ErrorLog.warn('download', "Couldn't tidy the downloads folder", e);
    }
  }

  List<DownloadedIssue> list() => listIn(settings);

  /// The downloads, read without a service. Throws if the list is damaged.
  static List<DownloadedIssue> listIn(SettingsService settings) {
    final raw = settings.prefs.getStringList(_manifestKey) ?? [];
    return raw
        .map((s) => DownloadedIssue.fromJson(jsonDecode(s) as Map<String, dynamic>))
        .toList();
  }

  /// Takes off the list each download whose file isn't on this tablet, as
  /// after the app's settings were restored to a new one: downloads aren't in
  /// Android's backup (v2.17 Item 10). Each goes as a deleted download does, so
  /// its unsent place is kept. [folder] is for tests. Never throws.
  Future<void> forgetMissing({Directory? folder}) async {
    try {
      final downloads = folder ??
          Directory(p.join(
              (await getApplicationDocumentsDirectory()).path, 'downloads'));
      for (final d in list()) {
        // Looked for by name too, as the leftovers are.
        if (File(d.localFilePath).existsSync() ||
            File(p.join(downloads.path, p.basename(d.localFilePath)))
                .existsSync()) {
          continue;
        }
        await delete(d.issueId);
        ErrorLog.info('download', 'Took a download whose file is gone off the list');
      }
    } catch (e) {
      ErrorLog.warn('download', "Couldn't check the downloads' files", e);
    }
  }

  DownloadedIssue? findByIssueId(int issueId) {
    for (final d in list()) {
      if (d.issueId == issueId) return d;
    }
    return null;
  }

  Future<DownloadedIssue> download(
    int issueId, {
    required String series,
    String? number,
    String? title,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final downloadsDir = p.join(dir.path, 'downloads');
    await Directory(downloadsDir).create(recursive: true);

    final (bytes, ext) = await api.downloadIssue(issueId);
    final path = p.join(downloadsDir, '$issueId$ext');
    // Written under another name until it has arrived whole and opens, so a
    // failed download leaves any copy already saved as it was.
    final part = File('$path.part');

    final int pageCount;
    try {
      await _write(bytes, part);
      pageCount = _countPages(part.path, ext);
      await part.rename(path);
    } catch (e) {
      ErrorLog.warn('download', "Couldn't keep a downloaded comic (issue $issueId)", e);
      try {
        await part.delete();
      } catch (_) {}
      rethrow;
    }

    final entry = DownloadedIssue(
      issueId: issueId,
      series: series,
      number: number,
      title: title,
      localFilePath: path,
      pageCount: pageCount,
      downloadedAt: DateTime.now().toUtc(),
    );
    _save(entry);
    return _describe(entry);
  }

  // What the server says about the issue, kept for telling later whether it is
  // still the same comic. The download stands without it: the next check fills
  // it in.
  Future<DownloadedIssue> _describe(DownloadedIssue entry) async {
    try {
      final server = await api.getIssue(entry.issueId);
      _dropOtherProgress(server);
      if (server.json case final json?) {
        await pages?.keepIssuePage(entry.issueId, json).catchError((Object e) {
          ErrorLog.warn('library', "Couldn't keep a download's issue page", e);
        });
      }
      final described = DownloadedIssue(
        issueId: entry.issueId,
        series: entry.series,
        number: entry.number,
        title: entry.title,
        localFilePath: entry.localFilePath,
        pageCount: entry.pageCount,
        downloadedAt: entry.downloadedAt,
        volume: server.volume,
        serverPageCount: server.pageCount,
      );
      final noted = await withNextFrom(api, described, server);
      update(noted);
      return noted;
    } catch (_) {
      return entry;
    }
  }

  // Progress waiting from an earlier download of another comic under this id
  // mustn't be taken for the new one's place.
  void _dropOtherProgress(Issue server) {
    final progress = SyncStore(settings.prefs);
    final removed = progress.find(server.id)?.removed;
    if (removed != null &&
        compareWithServer(removed, server) == IssueChange.differentComic) {
      progress.remove(server.id);
    }
  }

  Future<void> _write(Stream<List<int>> bytes, File file) async {
    final sink = file.openWrite();
    try {
      await sink.addStream(bytes);
    } finally {
      await sink.close();
    }
  }

  int _countPages(String path, String ext) {
    try {
      return localCbz.countPages(path);
    } catch (e) {
      // A CBR the app can't read isn't kept; the caller says why (v2.9
      // Item 5). Whatever else is wrong with it is just that it isn't a comic
      // archive the app reads.
      if (ext == '.cbr' && e is! ArchiveUnreadable) {
        throw ArchiveUnreadable(UnreadableReason.notSupported);
      }
      rethrow;
    }
  }

  void _save(DownloadedIssue entry) {
    _saveAll(list().where((d) => d.issueId != entry.issueId).toList()..add(entry));
  }

  /// Replaces the record of the same issue, if it is still downloaded.
  void update(DownloadedIssue entry) {
    _saveAll([
      for (final d in list()) d.issueId == entry.issueId ? entry : d,
    ]);
  }

  void _saveAll(List<DownloadedIssue> all) {
    settings.prefs.setStringList(
      _manifestKey,
      all.map((d) => jsonEncode(d.toJson())).toList(),
    );
  }

  /// Takes an issue off the download list. Its file and its place are left.
  void forget(int issueId) =>
      _saveAll(list().where((d) => d.issueId != issueId).toList());

  Future<void> delete(int issueId) async {
    final entry = findByIssueId(issueId);
    if (entry == null) return;
    try {
      await File(entry.localFilePath).delete();
    } catch (_) {
      // File already gone / inaccessible — manifest cleanup still proceeds.
    }
    forget(issueId);
    final progress = SyncStore(settings.prefs);
    // A matched file of this issue keeps its place. If the download didn't
    // match the server, the place was its own, not the file's.
    if (MatchedLinks(settings.prefs).find(issueId) != null) {
      if (!entry.isOnServer) progress.remove(issueId);
    } else if (entry.otherComic) {
      // It could only reach the other comic (BUG-071).
      progress.remove(issueId);
    } else {
      // Progress still waiting to be sent is kept until it has gone.
      progress.keepForSending(entry);
    }
  }
}
