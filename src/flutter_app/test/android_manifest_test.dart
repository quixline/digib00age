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
      for (final scheme in ['content', 'file']) {
        test('$type as a $scheme link', () {
          expect(
              activity('OpenFileActivity'),
              contains('<data android:scheme="$scheme" '
                  'android:mimeType="$type"/>'));
        });
      }
    }

    for (final scheme in ['content', 'file']) {
      test('by its .cbr name as a $scheme link', () {
        expect(
            activity('OpenFileActivity'),
            contains('<data android:scheme="$scheme" android:mimeType="*/*" '
                'android:pathPattern=".*\\\\.cbr"/>'));
      });
    }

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

  test('only one copy of the app can be running', () {
    expect(activity('MainActivity'),
        contains('android:launchMode="singleTask"'));
  });
}
