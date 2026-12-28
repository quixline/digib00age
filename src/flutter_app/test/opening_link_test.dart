// Links that open a comic, whether they start the app or reach it while it is
// running (BUG-069).
import 'package:digib00age/main.dart';
import 'package:digib00age/screens/reader_screen.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('each link opens its comic once, in place of any open one',
      (tester) async {
    const starting = 'digib00age://read/7';
    final messenger = tester.binding.defaultBinaryMessenger;
    MockStreamHandlerEventSink? links;
    // As the Android side of app_links does: the link that started the app can
    // be asked for, and is also the first thing a listener is sent.
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.app_links/messages'),
        (call) async => call.method == 'getInitialLink' ? starting : null);
    messenger.setMockStreamHandler(
        const EventChannel('com.llfbandit.app_links/events'),
        MockStreamHandler.inline(onListen: (_, sink) {
      links = sink;
      sink.success(starting);
    }));
    final settings = await loadSettings({'suppress_welcome': true});

    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    List<int> readers() => [
          for (final reader in tester.widgetList<ReaderScreen>(
              find.byType(ReaderScreen, skipOffstage: false)))
            reader.issueId,
        ];

    await tester.pumpWidget(Digib00ageApp(settings: settings));
    await settle();

    expect(readers(), [7]);

    links!.success('digib00age://read/8');
    await settle();

    expect(readers(), [8]);

    // A question left open over a comic goes with it.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    showDialog<void>(
      context: navigator.context,
      builder: (_) => const AlertDialog(title: Text('A question')),
    );
    await settle();

    links!.success('digib00age://read/9');
    await settle();

    expect(readers(), [9]);
    expect(find.text('A question', skipOffstage: false), findsNothing);

    // Back leaves the comic, with none behind it.
    navigator.pop();
    await settle();

    expect(readers(), isEmpty);

    // Any other page stays where it was.
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Another page'))));
    await settle();

    links!.success('digib00age://read/10');
    await settle();
    navigator.pop();
    await settle();

    expect(readers(), isEmpty);
    expect(find.text('Another page'), findsOneWidget);

    // Runs out the readers' timers.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
