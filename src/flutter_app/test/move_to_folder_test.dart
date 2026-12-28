// What is on screen while a download is moved into a folder (v2.8 Item 6).
import 'package:digib00age/services/download_mover.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/move_to_folder.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _failure = "Couldn't move this comic. The download is unchanged.";

void main() {
  late FakeMover mover;
  late GlobalKey<NavigatorState> navigator;
  MoveOutcome? outcome;

  // A page in a nested navigator, as in the app, with a button that moves.
  Future<void> show(WidgetTester tester, {bool choosesFolder = true}) async {
    mover = FakeMover()..choosesFolder = choosesFolder;
    navigator = GlobalKey<NavigatorState>();
    outcome = null;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: buildDarkTheme(),
      home: Scaffold(
        body: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (context) => TextButton(
              onPressed: () async =>
                  outcome = await moveToFolder(context, mover, 7),
              child: const Text('move'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('move'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> end(WidgetTester tester, MoveResult result) async {
    mover.finish(result);
    await tester.pumpAndSettle();
  }

  testWidgets('shows Moving until it is done, then says where it went',
      (tester) async {
    await show(tester);

    expect(mover.calls, [7]);
    expect(find.text('Moving…'), findsOneWidget);
    // It can't be dismissed.
    await tester.tapAt(const Offset(5, 5));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Moving…'), findsOneWidget);

    await end(tester,
        (outcome: MoveOutcome.moved, folder: 'Download/Comics'));

    expect(find.text('Moving…'), findsNothing);
    expect(find.text('Moved to Download/Comics'), findsOneWidget);
    expect(outcome, MoveOutcome.moved);
  });

  testWidgets('a failure says the download is unchanged', (tester) async {
    await show(tester);

    await end(tester, (outcome: MoveOutcome.failed, folder: null));

    expect(find.text('Moving…'), findsNothing);
    expect(find.text(_failure), findsOneWidget);
  });

  testWidgets('choosing no folder says nothing', (tester) async {
    await show(tester, choosesFolder: false);
    expect(find.text('Moving…'), findsNothing);

    await end(tester, (outcome: MoveOutcome.cancelled, folder: null));

    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('move'), findsOneWidget);
  });

  testWidgets("if something else closes Moving, no other page is closed",
      (tester) async {
    await show(tester);
    // As a comic opened from outside does.
    navigator.currentState!.pushAndRemoveUntil(
        MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('reader'))),
        (route) => route is! PopupRoute);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await end(tester,
        (outcome: MoveOutcome.moved, folder: 'Download/Comics'));

    expect(find.text('reader'), findsOneWidget);
  });
}
