// Choosing a comic from the device and listing it in Recent: the same from
// every screen that offers it.
import 'dart:async';

import '../screens/reader_screen.dart' show LocalReaderArgs;
import '../services/local_cbz_service.dart';
import '../services/settings_service.dart';

/// Lists [file] in Recent if it can be opened again, giving up access to
/// anything that drops off, and returns what the reader needs.
LocalReaderArgs rememberDeviceFile(
    SettingsService settings, LocalCbzService localCbz, DeviceFile file) {
  if (file.lasting) {
    final dropped = settings.addRecentFile(file.location,
        name: file.name, replaces: file.oldPath);
    for (final entry in dropped) {
      unawaited(localCbz.release(entry.location));
    }
  }
  return LocalReaderArgs(file.location,
      name: file.name, oldPath: file.oldPath);
}

/// The reader's arguments for a comic the user picks, or null if none was.
Future<LocalReaderArgs?> pickDeviceComic(
    SettingsService settings, LocalCbzService localCbz) async {
  final file = await localCbz.pickFile();
  return file == null ? null : rememberDeviceFile(settings, localCbz, file);
}
