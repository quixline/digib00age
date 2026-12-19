// Update notices (v2.14 Item 13). The app asks its own server what the newest
// version of the tablet app is, and compares it with its own. The server answers
// from the release list it keeps, so the app never contacts GitHub itself and
// the privacy policy ("only talks to your server") stays true.
//
// The Google Play build leaves all of this out: Play doesn't allow an app it
// distributes to update itself any other way, and Play handles its updates.
// Build it with `--dart-define=PLAY_BUILD=true`.

const bool kPlayBuild = bool.fromEnvironment('PLAY_BUILD');

const String releasesPage = 'https://github.com/quixline/digib00age/releases';

/// A version and where to get it, as the server tells it.
class UpdateTold {
  final String version;
  final String url;
  const UpdateTold(this.version, this.url);
}

/// [major, minor, patch] from "1.2.0", or null if it isn't a plain version.
List<int>? parseVersion(String text) {
  final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(text.trim());
  if (m == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!)];
}

/// Negative if [a] is older than [b], 0 if equal, positive if newer; null if
/// either isn't a plain version.
int? compareVersions(String a, String b) {
  final x = parseVersion(a);
  final y = parseVersion(b);
  if (x == null || y == null) return null;
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i] - y[i];
  }
  return 0;
}

/// What the server told about the tablet app, if it is newer than [mine].
/// Anything missing or unusable is no news, never an error.
UpdateTold? newerThan(Object? told, String mine) {
  if (told is! Map) return null;
  final version = told['version'];
  final url = told['url'];
  if (version is! String || url is! String) return null;
  final order = compareVersions(version, mine);
  if (order == null || order <= 0) return null;
  return UpdateTold(version, url);
}

/// The address came from a server, so it isn't trusted blindly: only this
/// project's GitHub release pages are opened, anything else gives the list.
String safeReleaseUrl(String url) =>
    RegExp(r'^https://github\.com/quixline/digib00age/releases(/|$)').hasMatch(url)
        ? url
        : releasesPage;
