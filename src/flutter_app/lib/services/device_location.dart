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

// Android's own storage puts the volume and the path in the link, as
// "primary:Download/Comics/a.cbz". Null for anything else.
({String short, String full})? _storageFolder(String location) {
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
  final colon = id.indexOf(':');
  if (colon < 0) return null;

  final volume = id.substring(0, colon);
  final folders = id.substring(colon + 1).split('/')
    ..removeLast(); // the file itself
  final internal = volume == 'primary' || volume == 'home';
  // "home" is Android's name for the Documents folder.
  if (volume == 'home') folders.insert(0, 'Documents');
  final storage = internal ? 'Internal storage' : 'SD card';
  final short = folders.isEmpty
      ? storage
      : [if (!internal) storage, ...folders].join('/');
  return (short: short, full: [storage, ...folders].join(' / '));
}
