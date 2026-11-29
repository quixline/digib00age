// Adding, removing and listing the folders on the tablet (v2.8 Item 3). Nothing
// is ever written into a folder or deleted from it.
import 'device_folders.dart';
import 'device_location.dart';
import 'file_catalogue.dart';

/// What came of "Add a folder".
enum AddResult { added, alreadyIncluded, cancelled }

/// An added folder as Manage folders shows it.
class FolderState {
  const FolderState({
    required this.folder,
    required this.fileCount,
    required this.reachable,
  });

  final AddedFolder folder;
  /// Comics in its last listing.
  final int fileCount;
  /// False once it couldn't be listed.
  final bool reachable;
}

/// Whether the folder at [innerTree] is the one at [outerTree] or inside it.
/// Only Android's own storage says where a folder is; for any other link this is
/// false.
bool folderContains(String outerTree, String innerTree) {
  final outer = storageId(outerTree), inner = storageId(innerTree);
  if (outer == null || inner == null) return false;
  return inner == outer ||
      // A whole volume, as "primary:".
      (outer.endsWith(':') && inner.startsWith(outer)) ||
      inner.startsWith('$outer/');
}

class FolderService {
  FolderService(this.device, this.files);

  final DeviceFolders device;
  final FileCatalogue files;

  // Those that couldn't be listed last time.
  final _unreachable = <String>{};
  Future<void>? _scanning;

  /// Whether folders can be added on this platform.
  bool get supported => device.supported;

  bool isReachable(String tree) => !_unreachable.contains(tree);

  /// Completes when the scan under way ends; at once if there is none.
  Future<void> get settled => _scanning ?? Future.value();

  /// Asks for a folder, adds it and lists it. A folder already covered by an
  /// added one isn't added; one that covers added folders takes their place.
  Future<AddResult> add() async {
    final picked = await device.pick();
    if (picked == null) return AddResult.cancelled;
    final added = await files.folders();
    final same = added.any((f) => f.tree == picked.tree);
    if (same || added.any((f) => folderContains(f.tree, picked.tree))) {
      // The same link's access is the one in use.
      if (!same) await device.release(picked.tree);
      return AddResult.alreadyIncluded;
    }
    await files.addFolder(AddedFolder(
        tree: picked.tree, name: picked.name, addedAt: DateTime.now().toUtc()));
    // Only once the new one is saved.
    for (final inner in added) {
      if (folderContains(picked.tree, inner.tree)) await remove(inner.tree);
    }
    await _list(picked.tree);
    return AddResult.added;
  }

  /// Takes a folder off the list. Its files and their saved places are kept.
  Future<void> remove(String tree) async {
    await files.removeFolder(tree);
    _unreachable.remove(tree);
    await device.release(tree);
  }

  /// Lists every folder again. A call made while one is running shares it.
  /// Never throws.
  Future<void> scan() =>
      _scanning ??= _scanAll().whenComplete(() => _scanning = null);

  Future<void> _scanAll() async {
    final List<AddedFolder> added;
    try {
      added = await files.folders();
    } catch (_) {
      return;
    }
    for (final folder in added) {
      await _list(folder.tree);
    }
  }

  // A folder that can't be listed keeps its last listing.
  Future<void> _list(String tree) async {
    final List<FoundFile> found;
    try {
      found = await device.list(tree);
    } catch (_) {
      _unreachable.add(tree);
      return;
    }
    _unreachable.remove(tree);
    try {
      await files.replaceFolderFiles(tree, found);
    } catch (_) {
      // Listed again at the next scan.
    }
  }

  /// Every added folder, oldest first.
  Future<List<FolderState>> states() async => [
        for (final folder in await files.folders())
          FolderState(
            folder: folder,
            fileCount: (await files.folderFiles(folder.tree)).length,
            reachable: isReachable(folder.tree),
          ),
      ];
}
