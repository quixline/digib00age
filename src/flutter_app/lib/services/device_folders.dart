// Folders added on the tablet (v2.8 Item 3). Android's folder picker gives a
// lasting link to a folder, and the native side lists what is in it
// (MainActivity.kt). Listing reads only names, sizes and dates. A move writes
// one file into a folder (v2.8 Item 6). An added folder can only be read; a
// folder chosen for a move can be written to until the move is done (v2.17
// Item 4).
import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('digib00age/local_file_picker');

/// A folder chosen in Android's picker.
class PickedFolder {
  const PickedFolder({required this.tree, required this.name});

  /// The folder's link.
  final String tree;
  final String name;
}

/// A comic found in an added folder.
class FoundFile {
  const FoundFile({
    required this.location,
    required this.name,
    required this.path,
    required this.size,
    required this.modified,
  });

  /// The file's link, which can be read while the folder is added.
  final String location;
  final String name;
  /// The folders between the added folder and the file, "/" between them; empty
  /// at the added folder's top.
  final String path;
  /// In bytes; 0 where Android doesn't say.
  final int size;
  /// When the file last changed, in milliseconds; 0 where Android doesn't say.
  final int modified;
}

class DeviceFolders {
  /// The app uses the default; tests say which platform they are on.
  DeviceFolders({bool? onAndroid}) : _android = onAndroid ?? Platform.isAndroid;

  final bool _android;

  /// Whether folders can be added on this platform.
  bool get supported => _android;

  /// The folder the user picks, kept readable from then on, and writable too
  /// if [forWriting] until [dropWrite]. Null if none was picked, or Android
  /// won't give lasting access to it.
  Future<PickedFolder?> pick({bool forWriting = false}) async {
    if (!_android) return null;
    final picked = await _channel.invokeMapMethod<String, Object?>(
        'pickFolder', forWriting);
    return picked == null
        ? null
        : PickedFolder(
            tree: picked['uri'] as String, name: picked['name'] as String);
  }

  /// Every comic in a folder and its subfolders. Throws if the folder can't be
  /// reached.
  Future<List<FoundFile>> list(String tree) async {
    if (!_android) return const [];
    final found = await _channel
        .invokeListMethod<Map<Object?, Object?>>('listFolder', tree);
    return [
      for (final f in found!)
        FoundFile(
          location: f['uri'] as String,
          name: f['name'] as String,
          path: f['path'] as String,
          size: f['size'] as int,
          modified: f['modified'] as int,
        ),
    ];
  }

  /// Copies the file at the path [source] into [folder], under a name listings
  /// leave out, and returns the copy's link. [folder] was picked for writing;
  /// [tree] is the added folder that is or holds it, and the link is the one
  /// its listing gives. Throws, leaving nothing behind, if it can't be written
  /// whole.
  Future<String> copyInto(String source,
      {required String tree, required String folder}) async {
    if (!_android) throw StateError('Folders need Android');
    return (await _channel.invokeMethod<String>('copyIntoFolder',
        {'source': source, 'tree': tree, 'folder': folder}))!;
  }

  /// The names of everything directly inside [folder]. Throws if it can't be
  /// listed.
  Future<List<String>> namesIn(
      {required String tree, required String folder}) async {
    if (!_android) return const [];
    return (await _channel.invokeListMethod<String>(
        'namesInFolder', {'tree': tree, 'folder': folder}))!;
  }

  /// Names a file made by [copyInto], and returns its new link. Throws.
  Future<String> rename(String location, String name) async {
    if (!_android) throw StateError('Folders need Android');
    return (await _channel.invokeMethod<String>(
        'renameMade', {'uri': location, 'name': name}))!;
  }

  /// Deletes a file made by [copyInto]; Android refuses any other. Never
  /// throws.
  Future<void> deleteMade(String location) async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('deleteMade', location);
    } catch (_) {
      // Left behind, it is hidden or a spare copy.
    }
  }

  /// Gives up the right to write to [tree], keeping the right to read it.
  /// Never throws.
  Future<void> dropWrite(String tree) async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('dropFolderWrite', tree);
    } catch (_) {
      // Given up at the next start.
    }
  }

  /// The folders picked for moves that an earlier run of the app didn't
  /// finish, the first time it is asked; none after that (v2.17 Item 7).
  /// Never throws.
  Future<List<String>> interruptedMoves() async {
    if (!_android) return const [];
    try {
      return await _channel.invokeListMethod<String>('interruptedMoves') ??
          const [];
    } catch (_) {
      return const [];
    }
  }

  /// The links of every folder Android lets the app into.
  Future<List<String>> held() async {
    if (!_android) return const [];
    return await _channel.invokeListMethod<String>('heldFolders') ?? const [];
  }

  /// Gives up access to a folder no longer added. Never throws.
  Future<void> release(String tree) async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('releaseFolder', tree);
    } catch (_) {
      // Kept access does no harm.
    }
  }
}
