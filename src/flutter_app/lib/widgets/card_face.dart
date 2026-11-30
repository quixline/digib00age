// The library's card face (frontend/css/style.css .cover-card--redesign): a
// gradient with no border, the cover flush with its top and sides, and the
// marks that sit on a cover.
import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// The web card keeps these two the same in either theme.
const cardProgressGreen = Color(0xFF3FB877);
const cardStarGold = Color(0xFFF0C419);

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

/// The dot on a cover that has been read.
class ReadMark extends StatelessWidget {
  const ReadMark({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Read',
        child: Container(
          key: const Key('read-mark'),
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: cardProgressGreen,
            shape: BoxShape.circle,
            border: Border.all(
                color: Colors.white.withValues(alpha: 0.95), width: 2),
          ),
        ),
      );
}

/// A favourite's heart, on its own fill so that it reads over any cover.
class FavouriteMark extends StatelessWidget {
  const FavouriteMark({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Favourite',
        container: true,
        child: Container(
          width: 14,
          height: 14,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.6),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.favorite, size: 10, color: Color(0xFFE02424)),
        ),
      );
}

/// How far through a part-read cover is.
class CardProgress extends StatelessWidget {
  const CardProgress(this.percent, {super.key});

  final int percent;

  @override
  Widget build(BuildContext context) {
    final pill = BorderRadius.circular(AppSpacing.radiusPill);
    return Semantics(
      label: '$percent% Read',
      container: true,
      child: ClipRRect(
        borderRadius: pill,
        child: Container(
          key: const Key('progress-track'),
          height: 5,
          color: Colors.black.withValues(alpha: 0.55),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: (percent / 100).clamp(0.0, 1.0),
            child: DecoratedBox(
              key: const Key('progress-fill'),
              decoration:
                  BoxDecoration(color: cardProgressGreen, borderRadius: pill),
            ),
          ),
        ),
      ),
    );
  }
}
