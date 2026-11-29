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

  test('only one copy of the app can be running', () {
    expect(activity('MainActivity'),
        contains('android:launchMode="singleTask"'));
  });
}
