// The library's card face (frontend/css/style.css .cover-card--redesign): a
// gradient with no border, the cover flush with its top and sides, and the
// marks that sit on a cover.
import 'package:flutter/material.dart';

import '../theme/icons.g.dart';
import '../theme/tokens.dart';
import 'dig_icon.dart';

class CardFace extends StatelessWidget {
  const CardFace({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  static const radius = 5.0;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final corners = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: corners,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: corners,
          // 160deg in the stylesheet: top to bottom, leaning right.
          gradient: LinearGradient(
            begin: const Alignment(-0.36, -1),
            end: const Alignment(0.36, 1),
            colors: [colors.cardTop, colors.cardBottom],
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap, child: child),
        ),
      ),
    );
  }
}

/// As many cards to a row as the library's grids have, each [heightFor] its
/// width.
SliverGridDelegate cardGridDelegate(
    double width, double Function(double cardWidth) heightFor) {
  final columns = (width / (AppSpacing.cardMin + AppSpacing.cardGap))
      .ceil()
      .clamp(1, 20);
  final cardWidth = (width - AppSpacing.cardGap * (columns - 1)) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: AppSpacing.cardGap,
    mainAxisSpacing: AppSpacing.cardGap,
    mainAxisExtent: heightFor(cardWidth),
  );
}

/// The bar at the foot of a cover: a percentage, or null for no bar.
int? barPercent(String state, int percent) => switch (state) {
      'read' => 100,
      'progress' || 'reading' => percent,
      _ => null,
    };

/// What sits on a cover, for a Stack that fills it (dev/docs/STYLE_SPEC.md).
List<Widget> coverMarks(
        {bool favourite = false, bool flagged = false, int? percent}) =>
    [
      if (percent != null)
        Positioned(left: 0, right: 0, bottom: 0, child: CardProgress(percent)),
      if (favourite)
        const Positioned(top: 6, right: 6, child: FavouriteMark()),
      // Clear of the bar.
      if (flagged) const Positioned(right: 6, bottom: 9, child: FlagMark()),
    ];

/// The bar down the left of a list row, green once a comic is begun. A list row
/// has this in place of the bar at the foot of its cover.
class RowStripe extends StatelessWidget {
  const RowStripe(this.state, {super.key});

  /// 'unread', 'progress' or 'reading', or 'read'.
  final String state;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('row-stripe'),
        width: 3,
        color: barPercent(state, 0) == null
            ? AppColors.of(context).border
            : AppMarks.progress,
      );
}

// An icon on its own disc, so that it reads over any cover.
class _Mark extends StatelessWidget {
  const _Mark(this.label,
      {super.key,
      required this.icon,
      required this.colour,
      required this.disc});

  final String label;
  final String icon;
  final Color colour;
  final Color disc;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        container: true,
        child: Container(
          width: AppMarks.size,
          height: AppMarks.size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: disc, shape: BoxShape.circle),
          // The drawings leave their own gap, so they are given the whole disc.
          child: DigIcon(icon, size: AppMarks.size, color: colour),
        ),
      );
}

/// A favourite's star.
class FavouriteMark extends StatelessWidget {
  const FavouriteMark({super.key});

  @override
  Widget build(BuildContext context) => const _Mark('Favourite',
      key: Key('favourite-mark'),
      icon: DigIcons.star,
      colour: AppMarks.star,
      disc: AppMarks.discDark);
}

/// The flag of a comic flagged for review.
class FlagMark extends StatelessWidget {
  const FlagMark({super.key});

  @override
  Widget build(BuildContext context) => const _Mark('Flagged for review',
      key: Key('flag-mark'),
      icon: DigIcons.flag,
      colour: AppMarks.flag,
      disc: AppMarks.discLight);
}

/// How far through a cover's comic is.
class CardProgress extends StatelessWidget {
  const CardProgress(this.percent, {super.key});

  final int percent;

  @override
  Widget build(BuildContext context) => Semantics(
        label: percent >= 100 ? 'Read' : '$percent% Read',
        container: true,
        child: Container(
          key: const Key('progress-track'),
          height: AppMarks.barHeight,
          color: AppMarks.track,
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: (percent / 100).clamp(0.0, 1.0),
            child: const ColoredBox(
                key: Key('progress-fill'), color: AppMarks.progress),
          ),
        ),
      );
}
