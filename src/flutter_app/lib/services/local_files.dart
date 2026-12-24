// Every comic on this device, as one list (v2.8 Items 2 and 3): downloads, the
// files in added folders and those opened one at a time, with the place saved
// for each and what the server last said about it (v2.8 Item 4). A matched
// file's place is its issue's, as a download's is (v2.8 Item 5).
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/downloaded_issue.dart';
import '../models/local_file.dart';
import '../models/server_details.dart';
import 'archive_listing.dart';
import 'device_folders.dart';
import 'device_library.dart';
import 'device_location.dart';
import 'download_service.dart';
import 'file_catalogue.dart';
import 'folder_service.dart';
import 'issue_check.dart';
import 'local_cbz_service.dart';
import 'match_store.dart';
import 'matched_links.dart';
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

/// Stands for the downloads in folder view, where an added folder is named by
/// its link.
const appFolder = 'app';

/// A folder as folder view shows it.
class FolderEntryTile {
  const FolderEntryTile({
    required this.name,
    required this.folder,
    required this.path,
    required this.folderCount,
    required this.fileCount,
  });

  final String name;
  /// The added folder's link, or [appFolder].
  final String folder;
  /// The folders between that and this one, "/" between them.
  final String path;
  /// What is directly inside it.
  final int folderCount;
  final int fileCount;
}

/// What folder view shows at one place: its folders, then its files.
class FolderLevel {
  const FolderLevel({required this.folders, required this.files});

  final List<FolderEntryTile> folders;
  final List<LocalFile> files;
}

/// The level of [folder] and [path], from the listed [files]. With no [folder],
/// the top: the reachable added folders, the downloads and the files opened on
/// their own.
FolderLevel folderLevel(
  List<LocalFile> files,
  List<FolderState> folders, {
  String? folder,
  String path = '',
}) {
  final downloads = [
    for (final f in files)
      if (f.isDownload) f,
  ];
  if (folder == appFolder) {
    return FolderLevel(folders: const [], files: downloads);
  }
  if (folder == null) {
    return FolderLevel(
      folders: [
        if (downloads.isNotEmpty)
          FolderEntryTile(
            name: 'Downloaded in app',
            folder: appFolder,
            path: '',
            folderCount: 0,
            fileCount: downloads.length,
          ),
        for (final s in folders)
          if (s.reachable)
            _tile(files, folderLabel(s.folder.tree, s.folder.name),
                s.folder.tree, ''),
      ],
      files: [
        for (final f in files)
          if (!f.isDownload && f.folder == null) f,
      ],
    );
  }
  return FolderLevel(
    folders: [
      for (final name in _subfolders(files, folder, path))
        _tile(files, name, folder, path.isEmpty ? name : '$path/$name'),
    ],
    files: _filesAt(files, folder, path),
  );
}

List<LocalFile> _filesAt(List<LocalFile> files, String folder, String path) => [
      for (final f in files)
        if (f.folder == folder && f.path == path) f,
    ];

// The names of the folders directly inside one, in order.
List<String> _subfolders(List<LocalFile> files, String folder, String path) {
  final inside = path.isEmpty ? '' : '$path/';
  return {
    for (final f in files)
      if (f.folder == folder &&
          f.path.isNotEmpty &&
          f.path.startsWith(inside))
        f.path.substring(inside.length).split('/').first,
  }.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

FolderEntryTile _tile(
        List<LocalFile> files, String name, String folder, String path) =>
    FolderEntryTile(
      name: name,
      folder: folder,
      path: path,
      folderCount: _subfolders(files, folder, path).length,
      fileCount: _filesAt(files, folder, path).length,
    );

// A saved place, wherever it is kept.
typedef _Place = ({int page, String status, DateTime? readAt});

const _Place _unread = (page: 0, status: 'unread', readAt: null);

_Place _placeFrom(PendingProgress record) {
  // Taking the server's place on opening isn't reading.
  final untouched = record.status == 'unread' && record.currentPage == 0;
  return (
    page: record.currentPage,
    status: record.status,
    readAt: untouched ? null : record.updatedAt,
  );
}

// The issue a matched file is, and its sync record if there is one.
typedef _Linked = ({int issueId, PendingProgress? record});

// Where a file is, going by the server's answer about its pages, and what the
// server said of the issue.
typedef _Known = ({LocalStatus status, ServerDetails? server});

_Known _knownFrom(FileAnswer? answer, ServerDetails? issue) {
  if (answer == null) return (status: LocalStatus.notChecked, server: null);
  if (answer.issueId == null) {
    return (status: LocalStatus.deviceOnly, server: null);
  }
  return (status: LocalStatus.serverAndDevice, server: issue);
}

// A matched issue is named as the server names it; a download keeps its own.
String _numbered(String series, String? number) =>
    number != null ? '$series #$number' : series;

String _titleOf(String fileName, ServerDetails? server) => server == null
    ? p.basenameWithoutExtension(fileName)
    : _numbered(server.series, server.number);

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
    required this.folders,
    required this.localCbz,
    required this.matches,
  });

  final SettingsService settings;
  final DownloadService downloads;
  final SyncStore syncStore;
  final DeviceLibrary library;
  final FileCatalogue files;
  final FolderService folders;
  final LocalCbzService localCbz;
  final MatchStore matches;

  /// In the order shown. Uses only what has been saved; no file is opened and
  /// no folder is listed. Files in a folder that can't be reached are left out.
  Future<List<LocalFile>> list() async {
    // Read once each: there may be thousands of files.
    final details = await _orElse(files.allDetails, <String, FileDetails>{});
    final comics = await _orElse(library.all, <String, DeviceComic>{});
    final answers =
        await _orElse(matches.fileAnswers, <String, FileAnswer>{});
    final issues =
        await _orElse(matches.serverIssues, <int, ServerDetails>{});
    final links = {
      for (final l in _links.all().values) l.fingerprint: l.issueId,
    };
    final records = syncStore.all();
    _Linked? linked(String? fingerprint) {
      final id = links[fingerprint];
      return id == null ? null : (issueId: id, record: records[id]);
    }

    _Known known(String? fingerprint) {
      final answer = answers[fingerprint];
      return _knownFrom(answer, issues[answer?.issueId]);
    }

    final inFolders = await _orElse(
        () async => [
              for (final folder in await files.folders())
                if (folders.isReachable(folder.tree))
                  for (final found in await files.folderFiles(folder.tree))
                    _folderCard(
                        folder,
                        found,
                        _current(found, details[found.location]),
                        (fingerprint) => comics[fingerprint],
                        known,
                        linked),
            ],
        <LocalFile>[]);
    // A file also opened on its own shows once, as the folder's.
    final covered = {for (final f in inFolders) _sameFile(f.location)};
    return [
      for (final d in downloads.list())
        _download(d, details[d.localFilePath], issues[d.issueId],
            records[d.issueId]),
      ...inFolders,
      for (final f in await _openedFiles())
        if (!covered.contains(_sameFile(f.location)))
          _opened(
              f,
              details[f.location],
              comics[details[f.location]?.fingerprint],
              known(details[f.location]?.fingerprint),
              linked(details[f.location]?.fingerprint)),
    ]..sort(_byLastRead);
  }

  // Why files tried this session couldn't be read, by location (v2.9 Item 5).
  // Kept while the app runs only: a file can be mended or replaced.
  final _unreadable = <String, UnreadableReason>{};

  /// Records why the file at [location] can't be read, or with null that it
  /// can. A card rebuilt afterwards says so.
  void noteUnreadable(String location, UnreadableReason? reason) {
    if (reason == null) {
      _unreadable.remove(location);
    } else {
      _unreadable[location] = reason;
    }
  }

  /// Where the card showing the file at [location] has it, which may be by
  /// another link; null if no card shows it.
  Future<String?> listedAs(String location) async {
    final same = _sameFile(location);
    return (await list())
        .where((f) => _sameFile(f.location) == same)
        .firstOrNull
        ?.location;
  }

  /// One card, rebuilt; null if the file is no longer listed.
  Future<LocalFile?> file(String location) async {
    for (final d in downloads.list()) {
      if (d.localFilePath == location) {
        return _download(
            d,
            await _details(location),
            await _orElse(() => matches.serverIssue(d.issueId), null),
            syncStore.find(d.issueId));
      }
    }
    final listed = await _orElse(() => files.folderFile(location), null);
    if (listed != null) {
      if (!folders.isReachable(listed.tree)) return null;
      final folder = (await files.folders())
          .where((f) => f.tree == listed.tree)
          .firstOrNull;
      if (folder == null) return null;
      final details = _current(listed.file, await _details(location));
      final comic = await _comic(details?.fingerprint);
      final known = await _known(details?.fingerprint);
      final linked = _linked(details?.fingerprint);
      return _folderCard(folder, listed.file, details, (_) => comic,
          (_) => known, (_) => linked);
    }
    for (final f in await _openedFiles()) {
      if (f.location != location) continue;
      final details = await _details(location);
      return _opened(f, details, await _comic(details?.fingerprint),
          await _known(details?.fingerprint), _linked(details?.fingerprint));
    }
    return null;
  }

  // The same for one file, asking the store for no more than it needs.
  Future<_Known> _known(String? fingerprint) async {
    final answer = fingerprint == null
        ? null
        : await _orElse(() => matches.fileAnswer(fingerprint), null);
    final id = answer?.issueId;
    return _knownFrom(
        answer,
        id == null
            ? null
            : await _orElse(() => matches.serverIssue(id), null));
  }

  MatchedLinks get _links => MatchedLinks(settings.prefs);

  _Linked? _linked(String? fingerprint) {
    final link =
        fingerprint == null ? null : _links.forFingerprint(fingerprint);
    return link == null
        ? null
        : (issueId: link.issueId, record: syncStore.find(link.issueId));
  }

  /// The card of the copy of an issue on this device: its download, or else a
  /// matched file. Null if there is none.
  Future<LocalFile?> copyOf(int issueId) async {
    final all = await list();
    final found = all.where((f) => f.issueId == issueId).firstOrNull ??
        all.where((f) => f.linkedIssueId == issueId).firstOrNull;
    if (found == null || !found.isDownload || found.sizeBytes != null) {
      return found;
    }
    // A download made since the files were last read.
    try {
      return found.withSize(File(found.location).lengthSync());
    } catch (_) {
      return found;
    }
  }

  // What tells one file from another, however its link was come by.
  static String _sameFile(String location) => storageId(location) ?? location;

  // Downloads still list if these can't be read.
  Future<List<OpenedFile>> _openedFiles() =>
      _orElse(files.opened, <OpenedFile>[]);

  /// Returns the place to the first page. The mark of a download or a matched
  /// file is queued for the server: the caller sends it.
  Future<void> markRead(LocalFile file, {required bool read}) async {
    final status = read ? 'read' : 'unread';
    final issueId = file.progressIssueId;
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
    // Dated, so that it is carried to the server if the file is matched later.
    await library.save(comic.copyWith(
        currentPage: 0, status: status, lastReadAt: DateTime.now().toUtc()));
    settings.removeLocalProgress(file.location);
  }

  /// Takes an opened file off the list. The file and its saved place are kept.
  Future<void> removeFromList(LocalFile file) async {
    await files.removeOpened(file.location);
    await localCbz.release(file.location);
  }

  Future<void> deleteDownload(LocalFile file) =>
      downloads.delete(file.issueId!);

  LocalFile _download(DownloadedIssue d, FileDetails? saved,
      ServerDetails? issue, PendingProgress? record) {
    // Never what is said of another comic that now has its id.
    final server = d.isOnServer &&
            issue != null &&
            !isAnotherComic(d, issue)
        ? issue
        : null;
    final stamp = d.downloadedAt.millisecondsSinceEpoch;
    final details = saved?.stamp == stamp ? saved : null;

    final place =
        record == null ? _placeByPath(d.localFilePath) : _placeFrom(record);
    final where = describeLocation(d.localFilePath, download: true);
    return LocalFile(
      location: d.localFilePath,
      title: _numbered(d.series, d.number),
      fileName: d.fileName,
      shortLocation: where.short,
      fullLocation: where.full,
      status: d.isOnServer
          ? LocalStatus.serverAndDevice
          : LocalStatus.deviceOnly,
      server: server,
      issueId: d.issueId,
      stamp: stamp,
      sizeBytes: details?.sizeBytes,
      pageCount: d.pageCount,
      coverPath: details?.coverPath,
      comicInfo: details?.comicInfo,
      fingerprint: details?.fingerprint,
      currentPage: place.page,
      readState: place.status,
      lastReadAt: place.readAt,
      notSynced: record?.isDirty ?? false,
    );
  }

  // Details read from the file as it was last listed, or null.
  static FileDetails? _current(FoundFile found, FileDetails? saved) =>
      saved != null &&
              saved.stamp == found.modified &&
              (found.size == 0 || saved.sizeBytes == found.size)
          ? saved
          : null;

  LocalFile _folderCard(
      AddedFolder folder,
      FoundFile found,
      FileDetails? current,
      DeviceComic? Function(String?) comicFor,
      _Known Function(String?) knownFor,
      _Linked? Function(String?) linkedFor) {
    // A CBR is only taken as readable once the app has read it (v2.9 Item 4);
    // until then, and if it can't be, nothing is known or kept about it.
    final extension = p.extension(found.name).toLowerCase();
    final supported =
        extension == '.cbr' ? current != null : extension == '.cbz';
    final details = supported ? current : null;
    final comic = comicFor(details?.fingerprint);
    final known = knownFor(details?.fingerprint);
    final linked = linkedFor(details?.fingerprint);
    final record = linked?.record;
    final place = !supported
        ? _unread
        : record != null
            ? _placeFrom(record)
            : _placeOf(found.location, comic);
    final where = describeLocation(found.location,
        provider: [folder.name, if (found.path.isNotEmpty) found.path]
            .join('/'));
    return LocalFile(
      location: found.location,
      title: _titleOf(found.name, known.server),
      fileName: found.name,
      shortLocation: where.short,
      fullLocation: where.full,
      status: supported ? known.status : null,
      server: known.server,
      folder: folder.tree,
      path: found.path,
      supported: supported,
      unreadable: supported ? null : _unreadable[found.location],
      stamp: found.modified,
      sizeBytes: found.size > 0 ? found.size : details?.sizeBytes,
      pageCount: details?.pageCount ?? comic?.pageCount,
      coverPath: details?.coverPath,
      comicInfo: details?.comicInfo,
      fingerprint: details?.fingerprint,
      currentPage: place.page,
      readState: place.status,
      lastReadAt: place.readAt,
      notSynced: record?.isDirty ?? false,
      linkedIssueId: linked?.issueId,
    );
  }

  LocalFile _opened(OpenedFile f, FileDetails? details, DeviceComic? comic,
      _Known known, _Linked? linked) {
    // A CBR is readable once the app has read it. Anything else listed earlier
    // is left to the reader.
    final supported =
        p.extension(f.name).toLowerCase() != '.cbr' || details != null;
    final record = linked?.record;
    final place = !supported
        ? _unread
        : record != null
            ? _placeFrom(record)
            : _placeOf(f.location, comic);
    final where = describeLocation(f.location, provider: f.provider);
    return LocalFile(
      location: f.location,
      title: _titleOf(f.name, known.server),
      fileName: f.name,
      shortLocation: where.short,
      fullLocation: where.full,
      status: supported ? known.status : null,
      server: known.server,
      supported: supported,
      unreadable: supported ? null : _unreadable[f.location],
      sizeBytes: details?.sizeBytes,
      pageCount: details?.pageCount ?? comic?.pageCount,
      coverPath: details?.coverPath,
      comicInfo: details?.comicInfo,
      fingerprint: details?.fingerprint,
      currentPage: place.page,
      readState: place.status,
      lastReadAt: place.readAt,
      notSynced: record?.isDirty ?? false,
      linkedIssueId: linked?.issueId,
    );
  }

  // The device library's place, or one saved the old way.
  _Place _placeOf(String location, DeviceComic? comic) => comic == null
      ? _placeByPath(location)
      : (
          page: comic.currentPage,
          status: comic.status,
          readAt: comic.lastReadAt,
        );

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

  // What can't be read leaves the card without it; the reader says what is
  // wrong.
  Future<T> _orElse<T>(Future<T> Function() read, T otherwise) async {
    try {
      return await read();
    } catch (_) {
      return otherwise;
    }
  }

  Future<FileDetails?> _details(String location) =>
      _orElse(() => files.details(location), null);

  Future<DeviceComic?> _comic(String? fingerprint) async => fingerprint == null
      ? null
      : await _orElse(() => library.find(fingerprint), null);
}
