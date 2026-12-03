// The app's typefaces ship inside it: nothing is fetched at run time, so the
// app looks the same with no internet (and the privacy answer is simply "no").
import 'package:digib00age/theme/tokens.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every Hanken Grotesk weight the app uses is bundled', () async {
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      final data =
          await rootBundle.load('assets/fonts/HankenGrotesk/HankenGrotesk-$w.ttf');
      expect(data.lengthInBytes, greaterThan(10000), reason: w);
    }
  });

  test('the themes use the bundled family', () {
    expect(buildLightTheme().textTheme.bodyMedium?.fontFamily, bodyFontFamily);
    expect(buildDarkTheme().textTheme.titleLarge?.fontFamily, bodyFontFamily);
  });
}
