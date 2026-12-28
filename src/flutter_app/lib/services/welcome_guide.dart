// The comic that comes with the app (v2.10 Item 1): a short guide to using it,
// bundled as an asset. It is put in the app's own storage so that it reads like
// any other comic on the device, listed once on the Local files page, and can be
// opened again from Settings whether or not it is still listed.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'file_catalogue.dart';
import 'local_cbz_service.dart';
import 'settings_service.dart';

class WelcomeGuide {
  /// Tests pass their own bundle and folder.
  WelcomeGuide({AssetBundle? bundle, Future<Directory> Function()? folder})
      : _bundle = bundle ?? rootBundle,
        _folder = folder ?? _defaultFolder;

  /// The comic inside the app.
  static const asset = 'assets/guide/welcome-guide.cbz';

  /// The name it has on the device, which gives its card its title.
  static const fileName = 'Welcome to digib00age.cbz';

  final AssetBundle _bundle;
  final Future<Directory> Function() _folder;

  static Future<Directory> _defaultFolder() async =>
      Directory(p.join((await getApplicationSupportDirectory()).path, 'guide'));

  /// The path of the comic, written out if it isn't there or is an older
  /// version than the one in this app.
  Future<String> ensureFile() async => (await _ensure()).path;

  // The same, saying whether it was written.
  Future<({String path, bool written})> _ensure() async {
    final bytes = (await _bundle.load(asset)).buffer.asUint8List();
    final folder = await _folder();
    await folder.create(recursive: true);
    final file = File(p.join(folder.path, fileName));
    final old = !await file.exists() || await file.length() != bytes.length;
    if (old) {
      // Written aside and renamed, so a cut-short write never leaves half a
      // comic behind.
      final aside = File('${file.path}.part');
      await aside.writeAsBytes(bytes, flush: true);
      await aside.rename(file.path);
    }
    return (path: file.path, written: old);
  }

  /// Lists the comic on the Local files page, the first time only. Never
  /// throws; a failure is tried again at the next start.
  Future<void> listOnce(FileCatalogue files, SettingsService settings,
      LocalCbzService localCbz) async {
    if (settings.welcomeGuideListed) {
      // The file isn't in Android's backup, though its listing is: after the
      // app is restored to a new tablet it is written again (v2.17 Item 10).
      // So is an older guide after the app is updated (v2.18 Item 11).
      try {
        final guide = await _ensure();
        if (guide.written) await _forgetDetails(files, guide.path);
      } catch (_) {}
      return;
    }
    try {
      final path = await ensureFile();
      final dropped = await files.addOpened(OpenedFile(
        location: path,
        name: fileName,
        addedAt: DateTime.now().toUtc(),
      ));
      for (final entry in dropped) {
        await localCbz.release(entry.location);
      }
      settings.welcomeGuideListed = true;
    } catch (_) {
      // Nothing is lost: the guide can still be opened from Settings.
    }
  }

  // A listed file is read once, so the guide is listed afresh for its new cover
  // and pages to be read. It keeps its place on the list; one taken off the
  // list stays off.
  Future<void> _forgetDetails(FileCatalogue files, String path) async {
    final listed =
        (await files.opened()).where((f) => f.location == path).firstOrNull;
    if (listed == null) return;
    await files.removeOpened(path);
    await files.addOpened(listed);
  }
}
