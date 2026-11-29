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

({String short, String full})? _storageFolder(String location) {
  final id = storageId(location);
  if (id == null) return null;
  final colon = id.indexOf(':');
  final volume = id.substring(0, colon);
  final folders = id.substring(colon + 1).split('/')
    ..removeLast(); // the file itself
  final internal = volume == 'primary';
  final storage = internal ? 'Internal storage' : 'SD card';
  final short = folders.isEmpty
      ? storage
      : [if (!internal) storage, ...folders].join('/');
  return (short: short, full: [storage, ...folders].join(' / '));
}
