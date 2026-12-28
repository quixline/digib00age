// The A-Z side bar on the tablet's library lists and Folder View (v2.14 Item 6):
// the web's rules for a title's letter (SPEC.md §20.13), and a rail that can be
// tapped or slid along.
import 'package:digib00age/models/folder_entry.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/models/series.dart';
import 'package:digib00age/screens/browse_screen.dart';
import 'package:digib00age/screens/folder_screen.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/az_rail.dart';
import 'package:digib00age/widgets/nav_rail.dart' show NavKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// Four titles under each of B to P, then one number: in the server's order.
final _names = [
  '2000 Nights',
  for (final letter in 'BCDEFGHIJKLMNOP'.split(''))
    for (var i = 1; i <= 4; i++) '$letter Comic $i',
];

Series _series(int id, String name) => Series.fromJson({
  'series_anchor_id': id,
  'series': name,
  'format_group': 'Series',
  'issue_count': 2,
  'cover_path': '/api/cover/$id',
});

class _Api extends FakeApi {
  List<String> names = _names;
  var folders = <String>[];
  var files = <String>[];

  @override
  Future<List<Series>> getLibrary({
    String? group,
    int? tabId,
    String? field,
    String? value,
    String? q,
  }) async => [for (var i = 0; i < names.length; i++) _series(i + 1, names[i])];

  @override
  Future<({List<FolderEntry> folders, List<Issue> files})> getFolderContents(
    int tabId,
    String path,
  ) async => (
    folders: [
      for (final name in folders)
        FolderEntry.fromJson({'name': name, 'issue_count': 1}),
    ],
    files: [
      for (var i = 0; i < files.length; i++)
        Issue.fromJson({'id': i + 1, 'series': files[i], 'number': '1'}),
    ],
  );
}

void main() {
  group('the letter a title is under', () {
    test('ignores a leading quote and The, A or An, as sorting does', () {
      expect(azLetter('The Amber Run'), 'A');
      expect(azLetter('A Mosaic'), 'M');
      expect(azLetter('An Orbit'), 'O');
      expect(azLetter("'Zenith'"), 'Z');
      expect(azLetter('Theory'), 'T');
    });

    test('is # for numbers and symbols, and plain for an accented letter', () {
      expect(azLetter('2000 AD'), '#');
      expect(azLetter(''), '#');
      expect(azLetter('Élan'), 'E');
      expect(azLetter('ōkami'), 'O');
      expect(azLetter('Šárka'), 'S');
    });

    test('a letter with no titles goes on to the next that has some', () {
      const present = {'#', 'M', 'R'};
      expect(azTarget(azLetters.indexOf('M'), present), 'M');
      expect(azTarget(azLetters.indexOf('A'), present), 'M');
      expect(azTarget(azLetters.indexOf('Q'), present), 'R');
      // Nothing after it: back to the last that has some.
      expect(azTarget(azLetters.indexOf('Z'), present), 'R');
    });
  });

  late _Api api;
  late SettingsService settings;

  setUp(() async {
    api = _Api();
    settings = await loadSettings();
  });

  // A tablet held sideways, less the header and the side menu.
  Future<void> host(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(body: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> browse(WidgetTester tester, {ViewMode mode = ViewMode.grid}) =>
      host(
        tester,
        BrowseScreen(
          api: api,
          settings: settings,
          filter: const BrowseFilter(kind: NavKind.all, label: 'All'),
          viewMode: mode,
          onViewModeChanged: (_) {},
        ),
      );

  Future<void> folder(WidgetTester tester) => host(
    tester,
    FolderScreen(
      api: api,
      filter: const FolderFilter(tabId: 1, tabName: 'Shelf'),
    ),
  );

  Finder letter(String l) => find.byKey(Key('az-$l'));
  final ring = find.byKey(const Key('az-ring'));
  final bubble = find.byKey(const Key('az-bubble'));

  Color? colourOf(WidgetTester tester, String l) => tester
      .widget<Text>(find.descendant(of: letter(l), matching: find.byType(Text)))
      .style!
      .color;

  Future<void> tapLetter(WidgetTester tester, String l) async {
    await tester.tapAt(tester.getCenter(letter(l)));
    await tester.pumpAndSettle();
  }

  // The ringed card, and that it is in sight.
  void expectRinged(WidgetTester tester, String title) {
    expect(ring, findsOneWidget);
    final card = find.ancestor(of: ring, matching: find.byType(InkWell)).first;
    expect(
      find.descendant(of: card, matching: find.text(title)),
      findsOneWidget,
    );
    final at = tester.getRect(ring);
    expect(at.top, greaterThanOrEqualTo(0));
    expect(at.top, lessThan(700));
  }

  testWidgets('a library list has the rail, # to Z, down its right', (
    tester,
  ) async {
    await browse(tester);

    for (final l in azLetters) {
      expect(letter(l), findsOneWidget);
    }
    final rail = tester.getRect(find.byType(AzRail));
    expect(rail.right, 1080);
    expect(rail.width, 32);
    // The covers stop short of it.
    expect(tester.getRect(find.byType(GridView)).right, rail.left);
  });

  testWidgets('letters on this page stand out, and ones with no titles are '
      'faded', (tester) async {
    await browse(tester);

    const colours = AppColors.dark;
    expect(colourOf(tester, 'B'), colours.accentHover);
    expect(colourOf(tester, 'P'), colours.textSecondary);
    expect(colourOf(tester, 'A'), colours.textMuted.withValues(alpha: 0.45));
  });

  testWidgets('tapping a letter goes to its page and rings its first title', (
    tester,
  ) async {
    await browse(tester);

    await tapLetter(tester, 'M');

    // 25 to a page: M Comic 1 is the 46th title.
    expectRinged(tester, 'M Comic 1');
    expect(find.text('B Comic 1'), findsNothing);
  });

  testWidgets(
    'sliding shows the letter under the finger and jumps on lifting',
    (tester) async {
      await browse(tester);

      final finger = await tester.startGesture(tester.getCenter(letter('C')));
      await tester.pump();
      expect(
        find.descendant(of: bubble, matching: find.text('C')),
        findsOneWidget,
      );
      await finger.moveTo(tester.getCenter(letter('N')));
      await tester.pump();
      expect(
        find.descendant(of: bubble, matching: find.text('N')),
        findsOneWidget,
      );
      // Nothing has moved yet.
      expect(ring, findsNothing);
      expect(find.text('B Comic 1'), findsOneWidget);

      await finger.up();
      await tester.pumpAndSettle();

      expect(bubble, findsNothing);
      expectRinged(tester, 'N Comic 1');
    },
  );

  testWidgets('a finger on a letter with no titles takes the next that has', (
    tester,
  ) async {
    await browse(tester);

    final finger = await tester.startGesture(tester.getCenter(letter('A')));
    await tester.pump();
    expect(
      find.descendant(of: bubble, matching: find.text('B')),
      findsOneWidget,
    );
    await finger.up();
    await tester.pumpAndSettle();

    expectRinged(tester, 'B Comic 1');
  });

  testWidgets('a touch the system takes back does nothing', (tester) async {
    await browse(tester);

    final finger = await tester.startGesture(tester.getCenter(letter('N')));
    await tester.pump();
    await finger.cancel();
    await tester.pumpAndSettle();

    expect(bubble, findsNothing);
    expect(ring, findsNothing);
    expect(find.text('B Comic 1'), findsOneWidget);
  });

  testWidgets('turning the page clears the ring', (tester) async {
    await browse(tester);
    await tapLetter(tester, 'M');

    await tester.tap(find.text('‹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('›'));
    await tester.pumpAndSettle();

    expect(ring, findsNothing);
  });

  testWidgets('in a list, a letter far down the page is scrolled to', (
    tester,
  ) async {
    settings.itemsPerPage = 100;
    await browse(tester, mode: ViewMode.list);

    await tapLetter(tester, 'P');

    expectRinged(tester, 'P Comic 1');
    await tapLetter(tester, 'C');
    expectRinged(tester, 'C Comic 1');
  });

  testWidgets('one letter gives nothing to jump to, so no rail', (
    tester,
  ) async {
    api.names = ['Lantern', 'The Lost'];

    await browse(tester);

    expect(find.byType(AzRail), findsNothing);
  });

  testWidgets('Folder View scrolls to the first folder under a letter', (
    tester,
  ) async {
    api.folders = [for (var i = 0; i < 40; i++) 'Box ${i + 10}', 'Vault'];
    api.files = ['Weekly'];
    await folder(tester);

    await tapLetter(tester, 'V');

    expectRinged(tester, 'Vault');
  });

  testWidgets('and to a comic when no folder is under it, by its series', (
    tester,
  ) async {
    api.folders = [for (var i = 0; i < 40; i++) 'Box ${i + 10}'];
    api.files = ['Amber', 'The Weekly'];
    await folder(tester);

    await tapLetter(tester, 'W');

    expectRinged(tester, 'The Weekly #1');
  });
}
