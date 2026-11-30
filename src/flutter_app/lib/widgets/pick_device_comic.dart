// Putting a comic from the device on the Local files page: picked with Add file,
// or sent with "Open With".
import 'dart:async';

import 'package:path/path.dart' as p;

import '../screens/reader_screen.dart' show LocalReaderArgs;
import '../services/file_catalogue.dart';
import '../services/local_cbz_service.dart';
import '../services/local_files.dart';

const _comicExtensions = {'.cbz', '.cbr'};

const _wrongKind = 'Only CBZ and CBR files can be added.';
const _cantAdd =
    "This file can't be added. Open it from your file manager to read it.";

// Lists [file], giving up access to anything that drops off. False if it
// couldn't be saved.
Future<bool> _list(
    FileCatalogue files, LocalCbzService localCbz, DeviceFile file) async {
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
    return true;
  } catch (_) {
    return false;
  }
}

/// Lists [file] if it can be opened again, and returns what the reader needs. A
/// file that can't be listed is still read.
Future<LocalReaderArgs> rememberDeviceFile(
    FileCatalogue files, LocalCbzService localCbz, DeviceFile file) async {
  if (file.lasting) await _list(files, localCbz, file);
  return LocalReaderArgs(file.location,
      name: file.name, oldPath: file.oldPath);
}

/// Asks for a comic and lists it on the Local files page, without opening it.
/// Returns what to tell the user, or null if nothing was picked.
Future<String?> addDeviceFile(LocalFilesService local, FileCatalogue files,
    LocalCbzService localCbz) async {
  try {
    final file = await localCbz.pickFile();
    if (file == null) return null;

    final shownAs = await local.listedAs(file.location);
    // A file turned away mustn't take access, or a copy, from a listed entry.
    Future<void> letGo() async {
      final kept = shownAs == file.location ||
          (await files.opened()).any((f) => f.location == file.location);
      if (!kept) await localCbz.release(file.location);
    }

    if (!_comicExtensions.contains(p.extension(file.name).toLowerCase())) {
      await letGo();
      return _wrongKind;
    }
    // Nothing is held for it.
    if (!file.lasting) return _cantAdd;
    if (shownAs != null) {
      await letGo();
      return '${file.name} is already in Local files';
    }
    if (!await _list(files, localCbz, file)) {
      await letGo();
      return _cantAdd;
    }
    return 'Added ${file.name}';
  } catch (_) {
    return _cantAdd;
  }
}
