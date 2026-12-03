// The notices owed for the library that unpacks CBRs (v2.9 Item 4), given to
// Flutter's licence page. The text is the notices of libarchive, the Android
// wrapper that carries it, and the compression libraries bundled in that.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The name the notices are listed under on the licence page.
const libarchivePackage = 'libarchive';

const _asset = 'assets/licences/libarchive.txt';

// The two typefaces bundled in the app, both under the SIL Open Font Licence.
const _fonts = {
  'Hanken Grotesk (font)': 'assets/licences/hanken-grotesk-ofl.txt',
  'Big Shoulders Display (font)': 'assets/licences/big-shoulders-display-ofl.txt',
};

void registerLicences() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        const [libarchivePackage], await rootBundle.loadString(_asset));
    for (final f in _fonts.entries) {
      yield LicenseEntryWithLineBreaks(
          [f.key], await rootBundle.loadString(f.value));
    }
  });
}
