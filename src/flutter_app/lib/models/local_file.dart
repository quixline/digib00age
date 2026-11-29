// One card on the Local files page (v2.8 Item 2): a file on this device, with
// what is known about it.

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
  });

  /// A path or a content link.
  final String location;
  final String title;
  final String fileName;
  final String shortLocation;
  final String fullLocation;
  final LocalStatus status;

  /// Set for a download.
  final int? issueId;
  /// A download: when it was downloaded, in milliseconds. Details read from an
  /// earlier copy don't count.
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

  bool get isDownload => issueId != null;

  /// A saved place needs something to be kept under.
  bool get canBeMarked => isDownload || fingerprint != null;

  int get progressPercent {
    final pages = pageCount ?? 0;
    return pages > 0 ? (currentPage / pages * 100).round() : 0;
  }
}
