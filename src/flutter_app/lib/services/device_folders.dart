// Folders added on the tablet (v2.8 Item 3). Android's folder picker gives a
// lasting link to a folder, and the native side lists what is in it
// (MainActivity.kt). Only names, sizes and dates are read.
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

  /// The folder the user picks, kept accessible from then on. Null if none was
  /// picked, or Android won't give lasting access to it.
  Future<PickedFolder?> pick() async {
    if (!_android) return null;
    final picked =
        await _channel.invokeMapMethod<String, Object?>('pickFolder');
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
