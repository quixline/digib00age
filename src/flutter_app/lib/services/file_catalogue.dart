// What the app keeps about files on the device: those opened one at a time, the
// folders added and what they hold, and what has been read from each file.
// Nothing here is ever synced.
import 'package:path/path.dart' as p;

import '../models/comic_info.dart';
import 'device_folders.dart';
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

/// A folder the user added.
class AddedFolder {
  /// The folder's link.
  final String tree;
  final String name;
  final DateTime addedAt;

  const AddedFolder({
    required this.tree,
    required this.name,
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

  /// What its ComicInfo.xml says, if it has one (v2.18 Item 6).
  final ComicInfo? comicInfo;

  /// Whether the file was looked at for a ComicInfo.xml. Details kept before
  /// v2.18 weren't, and are looked at once more for it.
  final bool comicInfoRead;

  const FileDetails({
    required this.location,
    this.sizeBytes,
    this.stamp,
    this.pageCount,
    this.fingerprint,
    this.coverPath,
    this.comicInfo,
    this.comicInfoRead = true,
  });

  FileDetails withComicInfo(ComicInfo? info) => FileDetails(
        location: location,
        sizeBytes: sizeBytes,
        stamp: stamp,
        pageCount: pageCount,
        fingerprint: fingerprint,
        coverPath: coverPath,
        comicInfo: info,
      );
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

  /// Every file's details, by location.
  Future<Map<String, FileDetails>> allDetails();

  /// Oldest first.
  Future<List<AddedFolder>> folders();

  /// Adds the folder. One already added is left as it was.
  Future<void> addFolder(AddedFolder folder);

  /// Forgets the folder, its listing and what was read from its files. Saved
  /// places are kept elsewhere.
  Future<void> removeFolder(String tree);

  /// The comics last listed in a folder, in no particular order.
  Future<List<FoundFile>> folderFiles(String tree);

  /// The listed comic at [location] and the folder it is in, or null.
  Future<({String tree, FoundFile file})?> folderFile(String location);

  /// Keeps a folder's new listing in place of its last. Ignored if the folder
  /// is no longer added.
  Future<void> replaceFolderFiles(String tree, List<FoundFile> files);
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
