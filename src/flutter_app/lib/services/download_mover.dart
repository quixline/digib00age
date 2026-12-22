// Moving a download into a folder on the tablet (v2.8 Item 6). The copy is
// checked, and recorded in the app, before the app's own copy is deleted; until
// then any failure leaves the download as it was.
import 'dart:io';

import 'package:path/path.dart' as p;

import 'download_service.dart';
import 'file_catalogue.dart';
import 'file_details.dart';
import 'folder_service.dart';
import 'matched_copies.dart';
import 'error_log.dart';

enum MoveOutcome { moved, cancelled, failed }

/// What came of a move; [folder] is where the comic went, if it did.
typedef MoveResult = ({MoveOutcome outcome, String? folder});

const MoveResult _cancelled = (outcome: MoveOutcome.cancelled, folder: null);
const MoveResult _failed = (outcome: MoveOutcome.failed, folder: null);

/// [wanted], a ".cbz" or ".cbr" name, or with the first number from 2 that
/// makes it none of [taken], whatever their case.
String _freeName(String wanted, Iterable<String> taken) {
  final used = {for (final name in taken) name.toLowerCase()};
  final kind = p.extension(wanted);
  final base = wanted.substring(0, wanted.length - kind.length);
  var name = wanted;
  for (var i = 2; used.contains(name.toLowerCase()); i++) {
    name = '$base ($i)$kind';
  }
  return name;
}

class DownloadMover {
  DownloadMover({
    required this.downloads,
    required this.folders,
    required this.files,
    required this.details,
    required this.copies,
  });

  final DownloadService downloads;
  final FolderService folders;
  final FileCatalogue files;
  final FileDetailsReader details;
  final MatchedCopies copies;

  bool _moving = false;

  /// Whether there are folders to move into.
  bool get supported => folders.supported;

  /// Asks for a folder and moves the download of [issueId] into it. [onCopying]
  /// is called once a folder has been chosen. A call made while a move is under
  /// way does nothing. Never throws.
  Future<MoveResult> move(int issueId,
      {required void Function() onCopying}) async {
    if (_moving) return _cancelled;
    _moving = true;
    MoveTarget? target;
    try {
      target = await folders.pickDestination();
      if (target == null) return _cancelled;
      onCopying();
      await _move(issueId, target);
      return (outcome: MoveOutcome.moved, folder: target.label);
    } catch (e) {
      ErrorLog.warn('download', "Couldn't move a download into a folder", e);
      return _failed;
    } finally {
      // The folder goes back to being read only (v2.17 Item 4).
      if (target != null) await folders.finishMove(target);
      _moving = false;
    }
  }

  Future<void> _move(int issueId, MoveTarget target) async {
    final download = downloads.findByIssueId(issueId)!;
    final source = await details.inspect(download.localFilePath);
    final device = folders.device;
    // The copy's link, which changes when it is named.
    var made = await device.copyInto(download.localFilePath,
        tree: target.tree, folder: target.folder);
    try {
      final copy = await details.inspect(made);
      if (copy.sizeBytes != source.sizeBytes ||
          copy.fingerprint != source.fingerprint) {
        throw StateError('The copy differs from the download');
      }
      final name = _freeName(download.movedName,
          await device.namesIn(tree: target.tree, folder: target.folder));
      made = await device.rename(made, name);
      await folders.relist(target.tree);
      final listed = (await files.folderFile(made))!.file;
      await details.read(made,
          stamp: listed.modified, size: listed.size > 0 ? listed.size : null);
      await copies.adopt(download,
          fingerprint: source.fingerprint,
          location: made,
          name: listed.name);
    } catch (_) {
      await device.deleteMade(made);
      await folders.relist(target.tree);
      rethrow;
    }
    try {
      await File(download.localFilePath).delete();
    } catch (_) {
      // The comic is in the folder; a copy left in the app does no harm.
    }
  }
}
