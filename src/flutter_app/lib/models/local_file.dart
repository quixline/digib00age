// One card on the Local files page (v2.8 Item 2): a file on this device, with
// what is known about it.
import '../services/archive_listing.dart';
import 'comic_info.dart';
import 'server_details.dart';

/// Where a comic exists.
enum LocalStatus {
  serverAndDevice('Server + Device'),
  deviceOnly('Device Only'),
  notChecked('Not checked yet');

  const LocalStatus(this.label);

  final String label;
}

class LocalFile {
  const LocalFile({
    required this.location,
    required this.title,
    required this.fileName,
    required this.shortLocation,
    required this.fullLocation,
    required this.status,
    this.folder,
    this.path = '',
    this.supported = true,
    this.unreadable,
    this.issueId,
    this.stamp,
    this.sizeBytes,
    this.pageCount,
    this.coverPath,
    this.fingerprint,
    this.currentPage = 0,
    this.readState = 'unread',
    this.lastReadAt,
    this.notSynced = false,
    this.server,
    this.linkedIssueId,
    this.comicInfo,
  });

  /// A path or a content link.
  final String location;
  final String title;
  final String fileName;
  final String shortLocation;
  final String fullLocation;
  /// Null for a file the app can't read yet, which has none.
  final LocalStatus? status;

  /// The added folder holding the file, by its link.
  final String? folder;
  /// The folders between [folder] and the file, "/" between them.
  final String path;
  /// Whether the app can read this file. A CBR can once the app has read it
  /// (v2.9 Item 4); until then, and if it can't be read, it can't.
  final bool supported;
  /// Why the app found it can't read this file, once it has tried (v2.9
  /// Item 5). Only for a file that isn't [supported].
  final UnreadableReason? unreadable;

  /// Whether the app is still finding out if it can read this file.
  bool get isChecking => !supported && unreadable == null;

  /// Whether this is a CBR by its name, and so worth trying to read.
  bool get isCbr => fileName.toLowerCase().endsWith('.cbr');

  /// Set for a download only; a matched file's issue is [server]'s.
  final int? issueId;
  /// A download: when it was downloaded; a file in a folder: when it last
  /// changed. In milliseconds. Details read from an earlier version don't count.
  final int? stamp;

  final int? sizeBytes;
  final int? pageCount;
  final String? coverPath;
  final String? fingerprint;
  final int currentPage;
  /// "unread", "reading" or "read".
  final String readState;
  final DateTime? lastReadAt;
  /// Whether progress is waiting to be sent to the server.
  final bool notSynced;

  /// What the server last said about the issue this file is matched to.
  final ServerDetails? server;

  /// The issue a matched file shares its place with.
  final int? linkedIssueId;

  /// What the file's own ComicInfo.xml says, if it has one (v2.18 Item 6).
  final ComicInfo? comicInfo;

  /// The issue whose sync record holds this file's place, if one does.
  int? get progressIssueId => issueId ?? linkedIssueId;

  bool get favorite => server?.favorite ?? false;

  bool get isDownload => issueId != null;

  /// A saved place needs something to be kept under.
  bool get canBeMarked => isDownload || fingerprint != null;

  LocalFile withSize(int bytes) => LocalFile(
        location: location,
        title: title,
        fileName: fileName,
        shortLocation: shortLocation,
        fullLocation: fullLocation,
        status: status,
        folder: folder,
        path: path,
        supported: supported,
        unreadable: unreadable,
        issueId: issueId,
        stamp: stamp,
        sizeBytes: bytes,
        pageCount: pageCount,
        coverPath: coverPath,
        fingerprint: fingerprint,
        currentPage: currentPage,
        readState: readState,
        lastReadAt: lastReadAt,
        notSynced: notSynced,
        server: server,
        linkedIssueId: linkedIssueId,
        comicInfo: comicInfo,
      );

  int get progressPercent {
    final pages = pageCount ?? 0;
    return pages > 0 ? (currentPage / pages * 100).round() : 0;
  }
}
