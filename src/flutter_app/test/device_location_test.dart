// Where a comic is, said in words (v2.8 Item 2).
import 'package:digib00age/services/device_location.dart';
import 'package:flutter_test/flutter_test.dart';

const _external = 'content://com.android.externalstorage.documents/document/';

void main() {
  test('a download is in the app', () {
    expect(describeLocation('/data/app/downloads/7.cbz', download: true), (
      short: 'In app',
      full: 'Inside digib00age (not visible in the file manager)'
    ));
  });

  test('a file in internal storage is named by its folder', () {
    expect(describeLocation('${_external}primary%3ADownload%2FComics%2Fa.cbz'), (
      short: 'Download/Comics',
      full: 'Internal storage / Download / Comics'
    ));
  });

  test('a file on a card says so', () {
    expect(describeLocation('${_external}1A2B-3C4D%3AComics%2Fa.cbz'),
        (short: 'SD card/Comics', full: 'SD card / Comics'));
  });

  test('a file at the top of storage has no folder to name', () {
    expect(describeLocation('${_external}primary%3Aa.cbz'),
        (short: 'Internal storage', full: 'Internal storage'));
  });

  test('a file from another app is named by that app', () {
    expect(describeLocation('content://some.cloud/doc/1', provider: 'Drive'),
        (short: 'Drive', full: 'Drive'));
  });

  test('anything else is just on this device', () {
    const onDevice = (short: 'On this device', full: 'On this device');

    expect(describeLocation('content://some.cloud/doc/1'), onDevice);
    expect(describeLocation('/data/user/0/app/cache/a.cbz'), onDevice);
  });

  test("an odd link doesn't throw", () {
    for (final odd in [
      '${_external}primary',
      '$_external%zz',
      'content://com.android.externalstorage.documents',
      'content://',
    ]) {
      expect(describeLocation(odd).short, isNotEmpty, reason: odd);
    }
  });
}
