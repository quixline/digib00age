// Adding, removing and listing the folders on the tablet (v2.8 Item 3). Nothing
// here writes into a folder or deletes from it. An added folder is only read
// (v2.17 Item 4). Only the user adding a folder puts it on the list: a move
// into any other leaves a comic listed on its own, and the app keeps the right
// to read that folder while it is (v2.18 Item 8).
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
/// that is or holds it, or [folder] itself where none does ([added] false), and
/// [label] what to call it.
typedef MoveTarget = ({String tree, String folder, String label, bool added});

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
  // Folders being chosen or written into: their access isn't yet in use by
  // anything the app lists.
  int _choosing = 0;

  /// Whether folders can be added on this platform.
  bool get supported => device.supported;

  bool isReachable(String tree) => !_unreachable.contains(tree);

  /// Completes when the scan under way ends; at once if there is none.
  Future<void> get settled => _scanning ?? Future.value();

  /// Asks for a folder, adds it and lists it. A folder already covered by an
  /// added one isn't added; one that covers added folders takes their place.
  Future<AddResult> add() async {
    _choosing++;
    try {
      final picked = await device.pick();
      if (picked == null) return AddResult.cancelled;
      return await _include(picked) ? AddResult.added : AddResult.alreadyIncluded;
    } finally {
      _choosing--;
    }
  }

  /// Asks for the folder to move a comic into. Null if none was chosen. It can
  /// be written to until [finishMove], which must be called for a target
  /// returned.
  Future<MoveTarget?> pickDestination() async {
    _choosing++;
    MoveTarget? target;
    try {
      final picked = await device.pick(forWriting: true);
      if (picked == null) return null;
      final covering = _covering(await files.folders(), picked.tree);
      return target = (
        tree: covering?.tree ?? picked.tree,
        folder: picked.tree,
        label: folderLabel(picked.tree, picked.name),
        added: covering != null,
      );
    } finally {
      if (target == null) _choosing--;
    }
  }

  /// Gives up the right to write that a move was given (v2.17 Item 4). Reading
  /// is kept for an added folder, and for one that now holds a comic listed on
  /// its own; otherwise all access goes. Never throws.
  Future<void> finishMove(MoveTarget target) async {
    try {
      if (target.added && target.tree == target.folder) {
        await device.dropWrite(target.folder);
      } else {
        await _letGo(target.folder);
      }
    } finally {
      _choosing--;
    }
  }

  // Whether a comic listed on its own is read through the access to [tree].
  // Taken to be so if that can't be told.
  Future<bool> _reachesListed(String tree) async {
    try {
      return (await files.opened())
          .any((f) => f.location.startsWith('$tree/'));
    } catch (e) {
      ErrorLog.warn('folders', "Couldn't read the listed comics", e);
      return true;
    }
  }

  // Gives up a folder that isn't, or is no longer, on the list.
  Future<void> _letGo(String tree) async => await _reachesListed(tree)
      ? device.dropWrite(tree)
      : device.release(tree);

  // A move cut short when the app was stopped kept its folder's access: what a
  // finished move gives up is given up now (v2.17 Item 7). Its hidden copy is
  // deleted as the app starts.
  Future<void> _finishInterruptedMoves(List<AddedFolder> added) async {
    for (final folder in await device.interruptedMoves()) {
      if (added.any((f) => f.tree == folder)) {
        await device.dropWrite(folder);
      } else {
        await _letGo(folder);
      }
    }
  }

  // A folder kept only for a comic moved into it is given up once the comic is
  // off the list.
  Future<void> _releaseUnused() async {
    try {
      final held = await device.held();
      final added = {for (final f in await files.folders()) f.tree};
      for (final tree in held) {
        if (added.contains(tree) || await _reachesListed(tree)) continue;
        // Looked at last, with nothing awaited before the release.
        if (_choosing > 0) return;
        await device.release(tree);
      }
    } catch (e) {
      ErrorLog.warn('folders', "Couldn't give up a folder's access", e);
    }
  }

  /// Lists a folder again, after any scan under way, which may have looked
  /// before the folder changed. Never throws.
  Future<void> relist(String tree) async {
    await settled;
    await _list(tree);
  }

  // The added folder that is or holds the one at [tree].
  static AddedFolder? _covering(List<AddedFolder> added, String tree) =>
      added.where((f) => f.tree == tree).firstOrNull ??
      added.where((f) => folderContains(f.tree, tree)).firstOrNull;

  // Adds and lists [picked]; false if an added folder already covers it.
  Future<bool> _include(PickedFolder picked) async {
    final added = await files.folders();
    final covering = _covering(added, picked.tree);
    if (covering != null) {
      // The same link's access is the one in use.
      if (covering.tree != picked.tree) await _letGo(picked.tree);
      return false;
    }
    await files.addFolder(AddedFolder(
        tree: picked.tree, name: picked.name, addedAt: DateTime.now().toUtc()));
    // Only once the new one is saved.
    for (final inner in added) {
      if (folderContains(picked.tree, inner.tree)) await remove(inner.tree);
    }
    await _list(picked.tree);
    return true;
  }

  /// Takes a folder off the list. Its files and their saved places are kept.
  Future<void> remove(String tree) async {
    await files.removeFolder(tree);
    _unreachable.remove(tree);
    await _letGo(tree);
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
    await _releaseUnused();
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
