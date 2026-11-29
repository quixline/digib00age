// Links that open a comic, whether they start the app or reach it while it is
// running (BUG-069).
import 'package:digib00age/main.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('each link opens its comic once', (tester) async {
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

    expect(readers(), [7, 8]);

    // Runs out the readers' timers.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
