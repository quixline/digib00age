// A CBR gives the fingerprint its pages would give as a CBZ, and the archives the
// app can't read say why (v2.9 Item 2). The samples were made by RAR itself
// (dev/tests/make_rar_fixtures.sh), most from the same pages as the zip samples
// in fingerprint_parity_test.dart, so their expected values are the zip's: worked
// out apart from this code. The server's own fingerprint for a CBR is v2.9
// Item 3, tested against these same files.
import 'dart:convert';
import 'dart:io';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _dir = 'test/fixtures/fingerprint';

void main() {
  final expected = jsonDecode(File('$_dir/expected_rar.json').readAsStringSync())
      as Map<String, dynamic>;
  final fingerprints = (expected['fingerprints'] as Map).cast<String, String>();
  final unreadable = (expected['unreadable'] as Map).cast<String, String>();

  test('every sample has an expected result, and none is left over', () {
    final samples = [
      for (final f in Directory(_dir).listSync())
        if (f.path.endsWith('.cbr')) f.uri.pathSegments.last,
    ]..sort();
    expect([...fingerprints.keys, ...unreadable.keys]..sort(), samples);
  });

  for (final MapEntry(key: name, value: code) in fingerprints.entries) {
    test('the app\'s fingerprint of $name', () {
      expect(LocalCbzService().fingerprint('$_dir/$name'), code);
    });
  }

  for (final MapEntry(key: name, value: reason) in unreadable.entries) {
    test('$name is unreadable: $reason', () {
      expect(
          () => LocalCbzService().fingerprint('$_dir/$name'),
          throwsA(isA<ArchiveUnreadable>()
              .having((e) => e.reason.name, 'reason', reason)));
    });
  }

  test('a CBR and a CBZ of the same pages have one fingerprint', () {
    final service = LocalCbzService();
    for (final name in ['plain', 'mac_junk', 'nested_mixed_case', 'unicode_order',
        'excluded_types', 'no_pages']) {
      final zip = service.fingerprint('$_dir/$name.cbz');
      for (final v in [4, 5]) {
        expect(service.fingerprint('$_dir/${name}_rar$v.cbr'), zip,
            reason: '$name as RAR$v');
      }
    }
  });

  test('the pages are counted as they are for a zip', () {
    final service = LocalCbzService();
    for (final name in ['plain', 'mac_junk', 'nested_mixed_case', 'unicode_order',
        'excluded_types', 'no_pages']) {
      for (final v in [4, 5]) {
        expect(service.countPages('$_dir/${name}_rar$v.cbr'),
            service.countPages('$_dir/$name.cbz'),
            reason: '$name as RAR$v');
      }
    }
  });

  test('what a CBR\'s card would show: pages and a fingerprint, no cover yet',
      () async {
    for (final v in [4, 5]) {
      final facts = await LocalCbzService().inspect('$_dir/plain_rar$v.cbr',
          background: <R>(R Function() work) async => work());

      expect(facts.pageCount, 3);
      expect(facts.fingerprint,
          LocalCbzService().fingerprint('$_dir/plain.cbz'));
      expect(facts.cover, isNull);
      expect(facts.sizeBytes, File('$_dir/plain_rar$v.cbr').lengthSync());
    }
  });

  test('a CBR\'s pages are listed, but are not read all at once', () {
    final service = LocalCbzService();
    expect(service.listPages('$_dir/plain_rar5.cbr'), hasLength(3));
    // They are unpacked first: readPageAsync (rar_reading_test.dart).
    expect(() => service.readPage('$_dir/plain_rar5.cbr', 0), throwsStateError);
  });
}
