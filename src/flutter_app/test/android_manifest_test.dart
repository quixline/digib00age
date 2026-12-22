import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// "Open With" must go to the app already running. A file manager that asks for a
// result (Google Files does) gets the screen it starts placed in its own task,
// whatever the launch mode, which made a second app with its own copy of the
// saved lists. So files arrive at a screen that only passes them on.
void main() {
  final manifest =
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

  // The declaration of one activity, from its name to its closing tag.
  String activity(String name) => RegExp(
          '<activity[^>]*android:name="\\.$name".*?</activity>',
          dotAll: true)
      .firstMatch(manifest)!
      .group(0)!;

  test('files arrive at the screen that passes them on', () {
    expect(activity('OpenFileActivity'), contains('application/x-cbz'));
    expect(activity('OpenFileActivity'), contains('pathPattern'));
    expect(activity('MainActivity'), isNot(contains('application/x-cbz')));
    expect(activity('MainActivity'), isNot(contains('pathPattern')));
  });

  // "Open With" for a CBR (v2.9 Item 5): file managers call it by several types,
  // as they do a CBZ, and some by nothing but its name.
  group('a CBR can be opened from a file manager', () {
    const types = [
      'application/x-cbr',
      'application/vnd.comicbook-rar',
      'application/x-rar-compressed',
      'application/vnd.rar',
      'application/x-rar',
    ];

    for (final type in types) {
      test('$type as a content link', () {
        expect(
            activity('OpenFileActivity'),
            contains('<data android:scheme="content" '
                'android:mimeType="$type"/>'));
      });
    }

    test('by its .cbr name as a content link', () {
      expect(
          activity('OpenFileActivity'),
          contains('<data android:scheme="content" android:mimeType="*/*" '
              'android:pathPattern=".*\\\\.cbr"/>'));
    });

    test('only the screen that passes files on takes them', () {
      for (final type in types) {
        expect(activity('MainActivity'), isNot(contains(type)));
      }
    });

    test('a CBZ is still opened the way it was', () {
      expect(activity('OpenFileActivity'),
          contains('android:pathPattern=".*\\\\.cbz"'));
      expect(activity('OpenFileActivity'),
          contains('android:mimeType="application/vnd.comicbook+zip"'));
    });
  });

  test('no file: links are taken (v2.17 Item 9)', () {
    expect(manifest, isNot(contains('android:scheme="file"')));
  });

  group("Android's backup (v2.17 Item 10)", () {
    const kept = [
      '<include domain="sharedpref" path="FlutterSharedPreferences.xml"/>',
      '<include domain="database" path="device_library.db"/>',
    ];
    String rules(String name) =>
        File('android/app/src/main/res/xml/$name.xml').readAsStringSync();

    test('the rules are named for both kinds of Android', () {
      expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
      expect(manifest,
          contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
    });

    test('only the settings and the device library go', () {
      final older = rules('backup_rules');
      final newer = rules('data_extraction_rules');
      for (final line in kept) {
        expect(older, contains(line));
        // In the cloud backup and in device transfer.
        expect(line.allMatches(newer), hasLength(2));
      }
      for (final text in [older, newer]) {
        expect(RegExp('<include ').allMatches(text), hasLength(
            text == older ? kept.length : kept.length * 2));
      }
    });
  });

  test('only one copy of the app can be running', () {
    expect(activity('MainActivity'),
        contains('android:launchMode="singleTask"'));
  });
}
