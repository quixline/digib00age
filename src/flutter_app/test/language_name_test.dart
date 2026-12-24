import 'package:flutter_test/flutter_test.dart';
import 'package:digib00age/services/language_name.dart';

void main() {
  test('a code shows as its language name', () {
    expect(languageName('en'), 'English');
    expect(languageName('EN-gb'), 'English');
    expect(languageName('fr'), 'French');
  });
  test('a code with no name is shown as it is', () {
    expect(languageName('xx'), 'xx');
  });
}
