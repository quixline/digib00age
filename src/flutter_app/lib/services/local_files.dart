// Everything on this device that can be read, as one list (v2.8 Item 2):
// downloads and the files opened one at a time, with the place saved for each.
import 'package:path/path.dart' as p;

import '../models/downloaded_issue.dart';
import '../models/local_file.dart';
import 'device_library.dart';
import 'device_location.dart';
import 'download_service.dart';
import 'file_catalogue.dart';
import 'local_cbz_service.dart';
import 'settings_service.dart';
import 'sync_store.dart';

enum LocalFilter {
  all(null),
  serverAndDevice(LocalStatus.serverAndDevice),
  deviceOnly(LocalStatus.deviceOnly),
  notChecked(LocalStatus.notChecked);

  const LocalFilter(this.status);

  /// The status kept; null keeps all.
  final LocalStatus? status;

  String get label => status?.label ?? 'All';
}

List<LocalFile> filterFiles(List<LocalFile> files, LocalFilter filter) => [
      for (final f in files)
        if (filter.status == null || f.status == filter.status) f,
    ];

/// Those whose title or file name holds [query], whatever its case.
List<LocalFile> searchFiles(List<LocalFile> files, String query) {
  final wanted = query.trim().toLowerCase();
  return [
    for (final f in files)
      if (f.title.toLowerCase().contains(wanted) ||
          f.fileName.toLowerCase().contains(wanted))
        f,
  ];
}

// A saved place, wherever it is kept.
typedef _Place = ({int page, String status, DateTime? readAt});

const _Place _unread = (page: 0, status: 'unread', readAt: null);

// Recently read first, newest first; the never read follow by title.
int _byLastRead(LocalFile a, LocalFile b) {
  final x = a.lastReadAt, y = b.lastReadAt;
  if (x != null && y != null) return y.compareTo(x);
  if (x != null) return -1;
  if (y != null) return 1;
  return a.title.toLowerCase().compareTo(b.title.toLowerCase());
}

class LocalFilesService {
  LocalFilesService({
    required this.settings,
    required this.downloads,
    required this.syncStore,
    required this.library,
    required this.files,
    required this.localCbz,
  });

  final SettingsService settings;
  final DownloadService downloads;
  final SyncStore syncStore;
  final DeviceLibrary library;
  final FileCatalogue files;
  final LocalCbzService localCbz;

  /// In the order shown. Uses only what has been saved; no file is opened.
  Future<List<LocalFile>> list() async => [
        for (final d in downloads.list()) await _download(d),
        for (final f in await _openedFiles()) await _opened(f),
      ]..sort(_byLastRead);

  /// One card, rebuilt; null if the file is no longer listed.
  Future<LocalFile?> file(String location) async {
    for (final d in downloads.list()) {
      if (d.localFilePath == location) return _download(d);
    }
    for (final f in await _openedFiles()) {
      if (f.location == location) return _opened(f);
    }
    return null;
  }

  // Downloads still list if these can't be read.
  Future<List<OpenedFile>> _openedFiles() async {
    try {
      return await files.opened();
    } catch (_) {
      return const [];
    }
  }

  /// Returns the place to the first page. A download's mark is queued for the
  /// server: the caller sends it.
  Future<void> markRead(LocalFile file, {required bool read}) async {
    final status = read ? 'read' : 'unread';
    final issueId = file.issueId;
    if (issueId != null) {
      syncStore.recordProgress(issueId, currentPage: 0, status: status);
      return;
    }
    final fingerprint = file.fingerprint;
    if (fingerprint == null) return;
    final comic = await library.find(fingerprint) ??
        DeviceComic(
          fingerprint: fingerprint,
          name: file.fileName,
          location: file.location,
          pageCount: file.pageCount ?? 0,
          currentPage: 0,
          status: status,
        );
    await library.save(comic.copyWith(currentPage: 0, status: status));
    settings.removeLocalProgress(file.location);
  }

  /// Takes an opened file off the list. The file and its saved place are kept.
  Future<void> removeFromList(LocalFile file) async {
    await files.removeOpened(file.location);
    await localCbz.release(file.location);
  }

  Future<void> deleteDownload(LocalFile file) =>
      downloads.delete(file.issueId!);

  Future<LocalFile> _download(DownloadedIssue d) async {
    final stamp = d.downloadedAt.millisecondsSinceEpoch;
    var details = await _details(d.localFilePath);
    if (details?.stamp != stamp) details = null;

    final record = syncStore.find(d.issueId);
    final _Place place;
    if (record == null) {
      place = _placeByPath(d.localFilePath);
    } else {
      // Taking the server's place on opening isn't reading.
      final untouched = record.status == 'unread' && record.currentPage == 0;
      place = (
        page: record.currentPage,
        status: record.status,
        readAt: untouched ? null : record.updatedAt,
      );
    }
    final where = describeLocation(d.localFilePath, download: true);
    return LocalFile(
      location: d.localFilePath,
      title: d.number != null ? '${d.series} #${d.number}' : d.series,
      fileName: p.basename(d.localFilePath),
      shortLocation: where.short,
      fullLocation: where.full,
      status: d.notOnServer
          ? LocalStatus.deviceOnly
          : LocalStatus.serverAndDevice,
      issueId: d.issueId,
      stamp: stamp,
      sizeBytes: details?.sizeBytes,
      pageCount: d.pageCount,
      coverPath: details?.coverPath,
      fingerprint: details?.fingerprint,
      currentPage: place.page,
      readState: place.status,
      lastReadAt: place.readAt,
      notSynced: record?.isDirty ?? false,
    );
  }

  Future<LocalFile> _opened(OpenedFile f) async {
    final details = await _details(f.location);
    final fingerprint = details?.fingerprint;
    DeviceComic? comic;
    if (fingerprint != null) {
      try {
        comic = await library.find(fingerprint);
      } catch (_) {
        // Shown as unread; the reader says what is wrong.
      }
    }
    final place = comic == null
        ? _placeByPath(f.location)
        : (
            page: comic.currentPage,
            status: comic.status,
            readAt: comic.lastReadAt,
          );
    final where = describeLocation(f.location, provider: f.provider);
    return LocalFile(
      location: f.location,
      title: p.basenameWithoutExtension(f.name),
      fileName: f.name,
      shortLocation: where.short,
      fullLocation: where.full,
      status: LocalStatus.notChecked,
      sizeBytes: details?.sizeBytes,
      pageCount: details?.pageCount ?? comic?.pageCount,
      coverPath: details?.coverPath,
      fingerprint: fingerprint,
      currentPage: place.page,
      readState: place.status,
      lastReadAt: place.readAt,
    );
  }

  // A place saved by path, before the device library.
  _Place _placeByPath(String location) {
    final old = settings.getLocalProgress(location);
    if (old == null) return _unread;
    final page = old.currentPage;
    final status = page == 0
        ? 'unread'
        : page >= old.totalPages - 1
            ? 'read'
            : 'reading';
    return (page: page, status: status, readAt: null);
  }

  Future<FileDetails?> _details(String location) async {
    try {
      return await files.details(location);
    } catch (_) {
      return null;
    }
  }
}
