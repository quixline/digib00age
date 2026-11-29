// Where a comic is, in words a card or a details panel can show. A link means
// nothing to read, except Android's own storage, which names the folder.

const _externalStorage = 'com.android.externalstorage.documents';

/// [short] for a card, [full] for the details panel. [provider] is the name of
/// the app providing a link.
({String short, String full}) describeLocation(
  String location, {
  String? provider,
  bool download = false,
}) {
  if (download) {
    return (
      short: 'In app',
      full: 'Inside digib00age (not visible in the file manager)'
    );
  }
  final folder = _storageFolder(location);
  if (folder != null) return folder;
  final name = provider ?? 'On this device';
  return (short: name, full: name);
}

/// Where a link to Android's own storage points, as
/// "primary:Download/Comics/a.cbz": the volume, then the path. The same for a
/// file however it was reached. Null for any other link or a path.
String? storageId(String location) {
  final List<String> segments;
  try {
    final link = Uri.parse(location);
    if (link.scheme != 'content' || link.authority != _externalStorage) {
      return null;
    }
    segments = link.pathSegments;
  } catch (_) {
    return null;
  }
  if (segments.isEmpty) return null;
  final id = segments.last;
  if (!id.contains(':')) return null;
  // "home" is Android's name for the Documents folder.
  if (!id.startsWith('home:')) return id;
  final rest = id.substring('home:'.length);
  return rest.isEmpty ? 'primary:Documents' : 'primary:Documents/$rest';
}

/// What an added folder is called: where it is in Android's storage, as
/// "Download/Comics", or else its own [name].
String folderLabel(String tree, String name) {
  final id = storageId(tree);
  return id == null ? name : _words(id, _folders(id)).short;
}

({String short, String full})? _storageFolder(String location) {
  final id = storageId(location);
  if (id == null) return null;
  // The last part is the file itself.
  return _words(id, _folders(id)..removeLast());
}

List<String> _folders(String id) {
  final path = id.substring(id.indexOf(':') + 1);
  return path.isEmpty ? [] : path.split('/');
}

({String short, String full}) _words(String id, List<String> folders) {
  final internal = id.startsWith('primary:');
  final storage = internal ? 'Internal storage' : 'SD card';
  final short = folders.isEmpty
      ? storage
      : [if (!internal) storage, ...folders].join('/');
  return (short: short, full: [storage, ...folders].join(' / '));
}
