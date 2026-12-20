/// The app's version, the same number as the server and every other app
/// (v2.14 Item 7). Written by `packaging/set_version.py`, which copies it from
/// `src/backend/version.py`: change it there, not here. The `+N` build counter
/// in pubspec.yaml is Android's own and isn't part of it.
const String appVersion = '1.2.0';

/// The website's contact form, with the app, version and platform in the address
/// so the form can fill them in. Nothing is sent from the app.
String reportProblemUrl() =>
    Uri.https('digib00age.cc', '/', {'app': 'tablet', 'version': appVersion, 'platform': 'android'})
        .replace(fragment: 'contact')
        .toString();
