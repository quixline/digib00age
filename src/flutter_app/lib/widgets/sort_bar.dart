// The basic sort bar (v2.18 Item 7, board 8): Sort (A–Z first) and its
// direction, then Favourites, Format, Genre and Year. A filter in use turns
// blue (Favourites gold) and gets a chip with ×; Clear all comes with the
// first chip. The same order and words as the Desktop Reader's bar.
import 'package:flutter/material.dart';

import '../services/sorting.dart';
import '../theme/tokens.dart';

class SortBar extends StatelessWidget {
  const SortBar({
    super.key,
    required this.value,
    required this.sorts,
    required this.options,
    required this.onChanged,
    this.showFavourites = true,
    this.newSortTurns = false,
  });

  final SortSetting value;
  final List<SortChoice> sorts;
  final SortOptions options;
  final ValueChanged<SortSetting> onChanged;

  /// Favourites are the server's: without one there is nothing for it to keep.
  final bool showFavourites;

  /// Choosing a sort sets its own way round: A to Z, and the newest first for
  /// the rest. Local files does, as its start isn't A to Z; the server screens
  /// keep the way chosen, as the Desktop Reader's bar does.
  final bool newSortTurns;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final shown = showFavourites ? value : value.copyWith(favourites: false);
    final chips = shown.chips;
    final sortLabel =
        sorts.where((s) => s.key == value.sort).map((s) => s.label).firstOrNull ??
            '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _Menu(
              key: const Key('sort-menu'),
              label: 'Sort: $sortLabel',
              plain: true,
              current: value.sort.name,
              choices: [for (final s in sorts) (value: s.key.name, label: s.label)],
              onChosen: (v) {
                final key = sorts.firstWhere((s) => s.key.name == v).key;
                onChanged(newSortTurns
                    ? value.copyWith(sort: key, desc: key != SortKey.alpha)
                    : value.copyWith(sort: key));
              },
            ),
            Tooltip(
              message: value.desc ? 'High to low' : 'Low to high',
              child: Semantics(
                button: true,
                label: value.desc
                    ? 'Sorted high to low. Switch to low to high'
                    : 'Sorted low to high. Switch to high to low',
                excludeSemantics: true,
                child: _Pill(
                  key: const Key('sort-direction'),
                  square: true,
                  onTap: () => onChanged(value.copyWith(desc: !value.desc)),
                  child: Icon(
                      value.desc ? Icons.arrow_downward : Icons.arrow_upward,
                      size: 18,
                      color: colors.textPrimary),
                ),
              ),
            ),
            Container(width: 1, height: 26, color: colors.border),
            if (showFavourites)
              Semantics(
                button: true,
                selected: value.favourites,
                child: _Pill(
                  key: const Key('sort-favourites'),
                  tone: value.favourites ? _Tone.gold : _Tone.off,
                  onTap: () =>
                      onChanged(value.copyWith(favourites: !value.favourites)),
                  child: _label(context, '★ Favourites',
                      value.favourites ? _Tone.gold : _Tone.off),
                ),
              ),
            _Menu(
              key: const Key('format-menu'),
              label: 'Format',
              current: value.format,
              choices: [
                (value: '', label: 'Any format'),
                for (final f in options.formats) (value: f, label: f),
              ],
              onChosen: (v) => onChanged(value.copyWith(format: v)),
            ),
            _Menu(
              key: const Key('genre-menu'),
              label: 'Genre',
              current: value.genre,
              choices: [
                (value: '', label: 'Any genre'),
                for (final g in options.genres) (value: g, label: g),
              ],
              onChosen: (v) => onChanged(value.copyWith(genre: v)),
            ),
            _Menu(
              key: const Key('year-menu'),
              label: 'Year',
              current: value.year,
              choices: [
                (value: '', label: 'Any year'),
                for (final y in options.years) (value: y, label: y),
              ],
              onChosen: (v) => onChanged(value.copyWith(year: v)),
            ),
          ],
        ),
        if (chips.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final c in chips) _Chip(c.label, () => onChanged(value.without(c.chip))),
              TextButton(
                key: const Key('sort-clear-all'),
                onPressed: () => onChanged(value.cleared),
                style: TextButton.styleFrom(foregroundColor: colors.accentText),
                child: const Text('Clear all'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

enum _Tone { off, on, gold, plain }

Widget _label(BuildContext context, String text, _Tone tone) {
  final colors = AppColors.of(context);
  final color = switch (tone) {
    _Tone.on => colors.accentText,
    _Tone.gold => colors.favouriteText,
    _Tone.plain => colors.textPrimary,
    _Tone.off => colors.textSecondary,
  };
  return Text(text,
      style: AppText.of(context).label(
          size: 13,
          color: color,
          weight: tone == _Tone.on || tone == _Tone.gold
              ? FontWeight.w700
              : FontWeight.w600));
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.child,
    required this.onTap,
    this.tone = _Tone.off,
    this.square = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final _Tone tone;
  final bool square;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final corners = BorderRadius.circular(AppSpacing.radiusPill);
    final edge = switch (tone) {
      _Tone.on => colors.accent,
      _Tone.gold => colors.favouriteGold,
      _ => colors.borderStrong,
    };
    return Material(
      color: tone == _Tone.on
          ? Color.alphaBlend(
              colors.accent.withValues(alpha: 0.16), colors.surfaceRaised)
          : colors.surfaceRaised,
      shape: RoundedRectangleBorder(
          borderRadius: corners, side: BorderSide(color: edge)),
      child: InkWell(
        borderRadius: corners,
        onTap: onTap,
        // Only as wide as its words: in a Wrap a centred box would take the
        // whole row.
        child: Container(
          constraints: BoxConstraints(minHeight: 40, minWidth: square ? 40 : 0),
          padding: EdgeInsets.symmetric(horizontal: square ? 0 : 14),
          child: Align(widthFactor: 1, heightFactor: 1, child: child),
        ),
      ),
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu({
    super.key,
    required this.label,
    required this.current,
    required this.choices,
    required this.onChosen,
    this.plain = false,
  });

  final String label;
  final String current;
  final List<({String value, String label})> choices;
  final ValueChanged<String> onChosen;

  /// The sort menu is never "in use": it always says what it is set to.
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tone = plain
        ? _Tone.plain
        : current.isEmpty
            ? _Tone.off
            : _Tone.on;
    return PopupMenuButton<String>(
      tooltip: label,
      onSelected: onChosen,
      position: PopupMenuPosition.under,
      color: colors.surfaceRaised,
      itemBuilder: (_) => [
        for (final c in choices)
          CheckedPopupMenuItem<String>(
            value: c.value,
            checked: c.value == current,
            child: Text(c.label),
          ),
      ],
      child: IgnorePointer(
        child: _Pill(
          tone: tone,
          onTap: () {},
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _label(context, label, tone),
              const SizedBox(width: 4),
              Icon(Icons.arrow_drop_down,
                  size: 18,
                  color: tone == _Tone.on ? colors.accentText : colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, this.onRemove);

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 2),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: AppText.of(context).label(size: 12.5)),
          IconButton(
            tooltip: 'Remove $label',
            onPressed: onRemove,
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.close, color: colors.textSecondary),
          ),
        ],
      ),
    );
  }
}
