// The list of device files opened lately: paths saved before files were read in
// place, and links with their names (v2.7 Item 5).
import 'package:digib00age/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  List<(String, String?)> listed(SettingsService settings) =>
      [for (final f in settings.recentFiles) (f.location, f.name)];

  List<String> locations(List<RecentFile> files) =>
      [for (final f in files) f.location];

  test('entries saved as paths load without a name', () async {
    final settings = await loadSettings({
      'recent_local_files': ['/cache/a.cbz', '/cache/b.cbz'],
    });

    expect(listed(settings), [('/cache/a.cbz', null), ('/cache/b.cbz', null)]);
  });

  test('a link is saved with its name, newest first', () async {
    final settings = await loadSettings({
      'recent_local_files': ['/cache/a.cbz'],
    });

    settings.addRecentFile('content://x/1', name: 'One {1}.cbz');
    final again = await SettingsService.load();

    expect(listed(again),
        [('content://x/1', 'One {1}.cbz'), ('/cache/a.cbz', null)]);
  });

  test('a file is listed once', () async {
    final settings = await loadSettings();
    settings.addRecentFile('content://x/1', name: 'One.cbz');
    settings.addRecentFile('content://x/2', name: 'Two.cbz');

    final dropped = settings.addRecentFile('content://x/1', name: 'Uno.cbz');

    expect(listed(settings),
        [('content://x/1', 'Uno.cbz'), ('content://x/2', 'Two.cbz')]);
    expect(dropped, isEmpty);
  });

  test("a file takes the place of its old copy's entry", () async {
    final settings = await loadSettings({
      'recent_local_files': ['/cache/a.cbz', '/cache/b.cbz'],
    });

    final dropped = settings.addRecentFile('content://x/b',
        name: 'b.cbz', replaces: '/cache/b.cbz');

    expect(locations(settings.recentFiles), ['content://x/b', '/cache/a.cbz']);
    expect(locations(dropped), ['/cache/b.cbz']);
  });

  test('a copy listed under its own old path stays listed', () async {
    final settings = await loadSettings({
      'recent_local_files': ['/cache/a.cbz'],
    });

    final dropped = settings.addRecentFile('/cache/a.cbz',
        name: 'a.cbz', replaces: '/cache/a.cbz');

    expect(listed(settings), [('/cache/a.cbz', 'a.cbz')]);
    expect(dropped, isEmpty);
  });

  test('the eleventh file pushes out the oldest, which is handed back',
      () async {
    final settings = await loadSettings();
    for (var i = 1; i <= 10; i++) {
      expect(settings.addRecentFile('content://x/$i', name: '$i'), isEmpty);
    }

    final dropped = settings.addRecentFile('content://x/11', name: '11');

    expect(settings.recentFiles, hasLength(10));
    expect(settings.recentFiles.first.location, 'content://x/11');
    expect(locations(dropped), ['content://x/1']);
  });

  test('either kind of entry can be removed', () async {
    final settings = await loadSettings({
      'recent_local_files': ['/cache/a.cbz'],
    });
    settings.addRecentFile('content://x/1', name: 'One.cbz');
    settings.addRecentFile('content://x/2', name: 'Two.cbz');

    settings.removeRecentFile('/cache/a.cbz');
    settings.removeRecentFile('content://x/1');

    expect(locations(settings.recentFiles), ['content://x/2']);
  });
}
