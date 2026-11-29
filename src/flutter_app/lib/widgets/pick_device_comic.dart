// Choosing a comic from the device and listing it on the Local files page: the
// same from every screen that offers it.
import 'dart:async';

import '../screens/reader_screen.dart' show LocalReaderArgs;
import '../services/file_catalogue.dart';
import '../services/local_cbz_service.dart';

/// Lists [file] if it can be opened again, giving up access to anything that
/// drops off, and returns what the reader needs. A file that can't be listed is
/// still read.
Future<LocalReaderArgs> rememberDeviceFile(
    FileCatalogue files, LocalCbzService localCbz, DeviceFile file) async {
  if (file.lasting) {
    try {
      final dropped = await files.addOpened(
        OpenedFile(
          location: file.location,
          name: file.name,
          provider: file.provider,
          addedAt: DateTime.now().toUtc(),
        ),
        replaces: file.oldPath,
      );
      for (final entry in dropped) {
        unawaited(localCbz.release(entry.location));
      }
    } catch (_) {
      // Not listed this time.
    }
  }
  return LocalReaderArgs(file.location,
      name: file.name, oldPath: file.oldPath);
}

/// The reader's arguments for a comic the user picks, or null if none was.
Future<LocalReaderArgs?> pickDeviceComic(
    FileCatalogue files, LocalCbzService localCbz) async {
  final file = await localCbz.pickFile();
  return file == null ? null : rememberDeviceFile(files, localCbz, file);
}
