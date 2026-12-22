// Adding, removing and listing the folders on the tablet (v2.8 Item 3). Nothing
// here writes into a folder or deletes from it. An added folder is only read
// (v2.17 Item 4).
import 'device_folders.dart';
import 'device_location.dart';
import 'file_catalogue.dart';
import 'error_log.dart';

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

/// Where a move writes: [folder] is the one chosen, [tree] the added folder
/// that is or holds it, and [label] what to call it.
typedef MoveTarget = ({String tree, String folder, String label});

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
    return await _include(picked) == null
        ? AddResult.added
        : AddResult.alreadyIncluded;
  }

  /// Asks for the folder to move a comic into, adding it if no added folder
  /// covers it. Null if none was chosen. It can be written to until
  /// [finishMove].
  Future<MoveTarget?> pickDestination() async {
    final picked = await device.pick(forWriting: true);
    if (picked == null) return null;
    final covering = await _include(picked, keepAccess: true);
    return (
      tree: covering ?? picked.tree,
      folder: picked.tree,
      label: folderLabel(picked.tree, picked.name),
    );
  }

  /// Gives up the right to write that a move was given (v2.17 Item 4): all
  /// access to the chosen folder, if it is reached through another added
  /// folder, or only the writing, if it is an added folder itself. Never
  /// throws.
  Future<void> finishMove(MoveTarget target) => target.tree == target.folder
      ? device.dropWrite(target.folder)
      : device.release(target.folder);

  // A move cut short when the app was stopped kept its folder's access: what a
  // finished move gives up is given up now (v2.17 Item 7). Its hidden copy is
  // deleted as the app starts.
  Future<void> _finishInterruptedMoves(List<AddedFolder> added) async {
    for (final folder in await device.interruptedMoves()) {
      if (added.any((f) => f.tree == folder)) {
        await device.dropWrite(folder);
      } else {
        await device.release(folder);
      }
    }
  }

  /// Lists a folder again, after any scan under way, which may have looked
  /// before the folder changed. Never throws.
  Future<void> relist(String tree) async {
    await settled;
    await _list(tree);
  }

  // Adds and lists [picked], unless an added folder covers it: that folder's
  // link is then returned. [keepAccess] keeps the picked folder's own access,
  // for a move to write through.
  Future<String?> _include(PickedFolder picked,
      {bool keepAccess = false}) async {
    final added = await files.folders();
    final covering = added.where((f) => f.tree == picked.tree).firstOrNull ??
        added.where((f) => folderContains(f.tree, picked.tree)).firstOrNull;
    if (covering != null) {
      // The same link's access is the one in use.
      if (covering.tree != picked.tree && !keepAccess) {
        await device.release(picked.tree);
      }
      return covering.tree;
    }
    await files.addFolder(AddedFolder(
        tree: picked.tree, name: picked.name, addedAt: DateTime.now().toUtc()));
    // Only once the new one is saved.
    for (final inner in added) {
      if (folderContains(picked.tree, inner.tree)) await remove(inner.tree);
    }
    await _list(picked.tree);
    return null;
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
    } catch (e) {
      ErrorLog.warn('folders', "Couldn't read the watched folders", e);
      return;
    }
    await _finishInterruptedMoves(added);
    for (final folder in added) {
      await _list(folder.tree);
    }
  }

  // A folder that can't be listed keeps its last listing.
  Future<void> _list(String tree) async {
    final List<FoundFile> found;
    try {
      found = await device.list(tree);
    } catch (e) {
      ErrorLog.warn('folders', "Couldn't list a watched folder", e);
      _unreachable.add(tree);
      return;
    }
    _unreachable.remove(tree);
    try {
      await files.replaceFolderFiles(tree, found);
    } catch (e) {
      ErrorLog.warn('folders', "Couldn't keep a folder's listing", e);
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
