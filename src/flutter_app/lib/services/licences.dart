// The notices owed for the library that unpacks CBRs (v2.9 Item 4), given to
// Flutter's licence page. The text is the notices of libarchive, the Android
// wrapper that carries it, and the compression libraries bundled in that.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The name the notices are listed under on the licence page.
const libarchivePackage = 'libarchive';

const _asset = 'assets/licences/libarchive.txt';

void registerLicences() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        const [libarchivePackage], await rootBundle.loadString(_asset));
  });
}
