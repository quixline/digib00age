import 'package:digib00age/theme/icons.g.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/dig_icon.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('every shared icon can be drawn', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Wrap(children: [for (final svg in DigIcons.all.values) DigIcon(svg)]),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(SvgPicture), findsNWidgets(DigIcons.all.length));
    for (final picture in DigIcons.all.values) {
      // The package's own parser, so a drawing it can't read fails here by name.
      await vg.loadPicture(SvgStringLoader(picture), null);
    }
  });

  testWidgets('an icon takes the size and colour it is given', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Center(child: DigIcon(DigIcons.home, size: 30, color: AppColors.dark.readGreen)),
    ));

    expect(tester.getSize(find.byType(SvgPicture)), const Size(30, 30));
    final loader = tester.widget<SvgPicture>(find.byType(SvgPicture)).bytesLoader as SvgStringLoader;
    expect(loader.theme?.currentColor, AppColors.dark.readGreen);
  });
}
