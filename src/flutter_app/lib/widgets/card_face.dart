// The desktop reader's card, which the web's is too: in a grid, the cover and
// then the words under it with no frame; in a list, a framed row with a bar
// down its side. Also the marks that sit on a cover.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/icons.g.dart';
import '../theme/tokens.dart';
import 'dig_icon.dart';

/// A card in a grid: nothing round it, the whole of it pressable.
class GridFace extends StatelessWidget {
  const GridFace({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: child,
    ),
  );
}

/// A cover in a grid: rounded, and lifted a little off the page.
class CoverBox extends StatelessWidget {
  const CoverBox({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(AppSpacing.radiusMd);
    return AspectRatio(
      aspectRatio: AppSpacing.coverRatio,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: corners,
          boxShadow: [
            BoxShadow(
              color: AppColors.of(context).shadowTint,
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: corners, child: child),
      ),
    );
  }
}

/// A row in a list: a framed box with its cover flush at the left.
class RowFace extends StatelessWidget {
  const RowFace({
    super.key,
    required this.child,
    this.onTap,
    this.dimmed = false,
    this.colour,
    this.radius = AppSpacing.radiusLg,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// A comic already read.
  final bool dimmed;
  final Color? colour;
  final double radius;

  /// A list's covers are as wide as the web's.
  static const coverWidth = 115.0;
  static const coverHeight = coverWidth / AppSpacing.coverRatio;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Opacity(
      opacity: dimmed ? 0.8 : 1,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colour ?? colors.surfaceCard,
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(radius),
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
SliverGridDelegateWithFixedCrossAxisCount cardGridDelegate(
  double width,
  double Function(double cardWidth) heightFor,
) {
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
List<Widget> coverMarks({
  bool favourite = false,
  bool flagged = false,
  int? percent,
}) => [
  if (percent != null)
    Positioned(left: 0, right: 0, bottom: 0, child: CardProgress(percent)),
  if (favourite) const Positioned(top: 6, right: 6, child: FavouriteMark()),
  // Clear of the bar.
  if (flagged) const Positioned(right: 6, bottom: 9, child: FlagMark()),
];

/// How far through a comic is by its pages, 0 to 100: none when its page count
/// isn't known.
int pagesPercent(int currentPage, int? pageCount) =>
    (pageCount ?? 0) > 0
    ? (currentPage * 100 / pageCount!).round().clamp(0, 100)
    : 0;

/// The bar down the left of a list row: a track that fills from the bottom to
/// the same figure as the bar at the foot of a grid cover (full when read, empty
/// when unread). A list row has this in place of that bar.
class RowStripe extends StatelessWidget {
  const RowStripe(this.state, {this.percent = 0, super.key});

  /// 'unread', 'progress' or 'reading', or 'read'.
  final String state;

  /// How far through, for a comic that is part-read.
  final int percent;

  @override
  Widget build(BuildContext context) {
    final fill = (barPercent(state, percent) ?? 0).clamp(0, 100);
    // A column of two parts, so the row's own height decides how tall the bar is
    // and the fill, last, sits at the bottom.
    return SizedBox(
      width: 3,
      child: Column(
        key: const Key('row-stripe'),
        children: [
          if (fill < 100)
            Expanded(
              flex: 100 - fill,
              child: ColoredBox(
                color: AppColors.of(context).borderStrong,
                child: const SizedBox.expand(),
              ),
            ),
          if (fill > 0)
            Expanded(
              flex: fill,
              child: const ColoredBox(
                key: Key('row-stripe-fill'),
                color: AppMarks.progress,
                child: SizedBox.expand(),
              ),
            ),
        ],
      ),
    );
  }
}

// An icon on its own disc, so that it reads over any cover.
class _Mark extends StatelessWidget {
  const _Mark(
    this.label, {
    super.key,
    required this.icon,
    required this.colour,
    required this.disc,
  });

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
  Widget build(BuildContext context) => const _Mark(
    'Favourite',
    key: Key('favourite-mark'),
    icon: DigIcons.star,
    colour: AppMarks.star,
    disc: AppMarks.discDark,
  );
}

/// The flag of a comic flagged for review.
class FlagMark extends StatelessWidget {
  const FlagMark({super.key});

  @override
  Widget build(BuildContext context) => const _Mark(
    'Flagged for review',
    key: Key('flag-mark'),
    icon: DigIcons.flag,
    colour: AppMarks.flag,
    disc: AppMarks.discLight,
  );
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
          key: Key('progress-fill'),
          color: AppMarks.progress,
        ),
      ),
    ),
  );
}
