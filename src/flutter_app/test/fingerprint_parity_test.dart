// The server works out the same fingerprint (backend/page_fingerprint.py). Both
// sides are tested against these sample archives (v2.8 Item 4).
import 'dart:convert';
import 'dart:io';

import 'package:digib00age/services/local_cbz_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _dir = 'test/fixtures/fingerprint';

void main() {
  final expected =
      (jsonDecode(File('$_dir/expected.json').readAsStringSync()) as Map)
          .cast<String, String>();

  test('every sample has an expected fingerprint', () {
    final samples = [
      for (final f in Directory(_dir).listSync())
        if (f.path.endsWith('.cbz')) f.uri.pathSegments.last,
    ]..sort();
    expect(expected.keys.toList()..sort(), samples);
  });

  for (final MapEntry(key: name, value: code) in expected.entries) {
    test('the app\'s fingerprint of $name', () {
      expect(LocalCbzService().fingerprint('$_dir/$name'), code);
    });
  }
}
