// The picture behind an issue page is the web's: the cover barely blurred and
// faint, fading in from the top and out again. A series page keeps its own.
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/blurred_backdrop.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child, ThemeData theme) =>
      tester.pumpWidget(MaterialApp(theme: theme, home: child));

  Iterable<List<Color>> fades(WidgetTester tester) => tester
      .widgetList<DecoratedBox>(find.byType(DecoratedBox))
      .map((box) => box.decoration)
      .whereType<BoxDecoration>()
      .map((decoration) => decoration.gradient)
      .whereType<LinearGradient>()
      .map((gradient) => gradient.colors);

  for (final (name, theme, colors) in [
    ('dark', buildDarkTheme(), AppColors.dark),
    ('light', buildLightTheme(), AppColors.light),
  ]) {
    testWidgets('an issue page backdrop follows the web ($name)', (
      tester,
    ) async {
      await pump(
        tester,
        const BlurredBackdrop(imageUrl: 'http://s/cover', issue: true),
        theme,
      );

      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        colors.backdropOpacity,
      );
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).imageFilter,
        ui.ImageFilter.blur(
          sigmaX: colors.backdropBlur,
          sigmaY: colors.backdropBlur,
        ),
      );
      expect(
        tester
            .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .alignment,
        Alignment.topCenter,
      );
      expect(fades(tester).single, [
        colors.canvas,
        colors.canvas.withValues(alpha: 0),
        colors.canvas,
      ]);
    });
  }

  testWidgets('a series page backdrop is as it was', (tester) async {
    await pump(
      tester,
      const BlurredBackdrop(imageUrl: 'http://s/cover'),
      buildDarkTheme(),
    );

    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0.28);
    expect(fades(tester).single.first, Colors.transparent);
  });
}
