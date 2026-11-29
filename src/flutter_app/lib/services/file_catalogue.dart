// What the app keeps about files on the device: those opened one at a time, and
// what has been read from each file. Nothing here is ever synced.
import 'package:path/path.dart' as p;

import 'settings_service.dart';

/// A file picked, or sent with "Open With", that can be opened again.
class OpenedFile {
  /// A path or a content link.
  final String location;
  /// The file's own name, which a link doesn't show.
  final String name;
  /// The app providing a link, if known.
  final String? provider;
  final DateTime addedAt;

  const OpenedFile({
    required this.location,
    required this.name,
    this.provider,
    required this.addedAt,
  });
}

/// What was read from a file, so that it needn't be read again.
class FileDetails {
  final String location;
  final int? sizeBytes;
  /// Changes when the file has been replaced, where that can be told.
  final int? stamp;
  final int? pageCount;
  /// See LocalCbzService.fingerprint.
  final String? fingerprint;
  final String? coverPath;

  const FileDetails({
    required this.location,
    this.sizeBytes,
    this.stamp,
    this.pageCount,
    this.fingerprint,
    this.coverPath,
  });
}

/// The most files opened one at a time that stay listed. Android limits how
/// many links an app can keep access to.
const openedFileLimit = 100;

abstract class FileCatalogue {
  /// Newest first.
  Future<List<OpenedFile>> opened();

  /// Lists [file], in place of [replaces] if that is listed. Returns the
  /// entries no longer listed, so that access to them can be given up.
  Future<List<OpenedFile>> addOpened(OpenedFile file, {String? replaces});

  Future<void> removeOpened(String location);

  Future<FileDetails?> details(String location);

  /// Adds the details, or replaces those for the same location.
  Future<void> saveDetails(FileDetails details);
}

/// Moves the old Recent list into [files]. It is cleared only once every entry
/// is saved, so a failure loses nothing and the move can be tried again.
Future<void> moveRecentFiles(
    SettingsService settings, FileCatalogue files) async {
  final recent = settings.recentFiles;
  if (recent.isEmpty) return;
  final now = DateTime.now().toUtc();
  for (var i = recent.length - 1; i >= 0; i--) {
    final entry = recent[i];
    await files.addOpened(OpenedFile(
      location: entry.location,
      name: entry.name ?? p.basename(entry.location),
      // Keeps their order: the first was the newest.
      addedAt: now.subtract(Duration(milliseconds: i)),
    ));
  }
  settings.clearRecentFiles();
}
