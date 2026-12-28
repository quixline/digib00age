// The A-Z side bar (v2.14 Item 6): # and A to Z down the right of a list that
// is in A-Z order. Touch a letter, or slide to one and lift. The letter rules
// are the web's (frontend/js/azRail.js, dev/docs/SPEC.md §20.13).
import 'dart:math' show min;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/tokens.dart';

const azLetters = [
  '#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', //
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
];

// Dart can't take an accent off a letter, so here is each one that has a plain
// letter under it.
const _accented = {
  'A': 'àáâãäåāăąǎǟǡǻȁȃȧ',
  'C': 'çćĉċč',
  'D': 'ď',
  'E': 'èéêëēĕėęěȅȇȩ',
  'G': 'ĝğġģǧǵ',
  'H': 'ĥȟ',
  'I': 'ìíîïĩīĭįǐȉȋ',
  'J': 'ĵǰ',
  'K': 'ķǩ',
  'L': 'ĺļľ',
  'N': 'ñńņňǹ',
  'O': 'òóôõöōŏőơǒǫǭȍȏȫȭȯȱ',
  'R': 'ŕŗřȑȓ',
  'S': 'śŝşšș',
  'T': 'ţťț',
  'U': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗ',
  'W': 'ŵ',
  'Y': 'ýÿŷȳ',
  'Z': 'źżž',
};

final _leadingQuote = RegExp('^[\'"]');
final _leadingArticle = RegExp(r'^(the|a|an)\s+', caseSensitive: false);

/// The letter a title is under: the first of its name without a leading quote,
/// The, A or An, or any accent; '#' for anything that isn't A to Z.
String azLetter(String name) {
  final key = name
      .replaceFirst(_leadingQuote, '')
      .replaceFirst(_leadingArticle, '')
      .toLowerCase();
  if (key.isEmpty) return '#';
  final first = key[0];
  for (final MapEntry(key: plain, value: marked) in _accented.entries) {
    if (marked.contains(first)) return plain;
  }
  final upper = first.toUpperCase();
  return azLetters.contains(upper) ? upper : '#';
}

/// Whether there is more than one letter to jump between.
bool azUseful(Iterable<String> letters) => letters.toSet().length > 1;

/// The letter a touch at [index] of [azLetters] means: one with no titles goes
/// on to the next that has some, or back if none does.
String azTarget(int index, Set<String> present) {
  for (var i = index; i < azLetters.length; i++) {
    if (present.contains(azLetters[i])) return azLetters[i];
  }
  for (var i = index; i >= 0; i--) {
    if (present.contains(azLetters[i])) return azLetters[i];
  }
  return azLetters[index];
}

/// Scrolls to [target], which is about [estimate] down the list. A list's rows
/// can be taller than the estimate allows for, and a row isn't built until it
/// is near, so it goes on a screen at a time until there it is.
Future<void> azReveal(
  ScrollController scroll,
  GlobalKey target,
  double estimate,
) async {
  final frames = WidgetsBinding.instance;
  // The page holding it has to be on screen first.
  await frames.endOfFrame;
  if (!scroll.hasClients) return;
  double within(double offset) =>
      offset.clamp(0.0, scroll.position.maxScrollExtent);
  scroll.jumpTo(within(estimate));
  await frames.endOfFrame;
  while (scroll.hasClients &&
      target.currentContext == null &&
      scroll.offset < scroll.position.maxScrollExtent) {
    scroll.jumpTo(within(scroll.offset + scroll.position.viewportDimension));
    await frames.endOfFrame;
  }
  final found = target.currentContext;
  if (found != null && found.mounted) await Scrollable.ensureVisible(found);
}

class AzRail extends StatefulWidget {
  const AzRail({
    super.key,
    required this.present,
    this.here = const {},
    this.picked,
    required this.onJump,
  });

  static const width = 32.0;

  /// The letters that have titles; the rest are faded.
  final Set<String> present;

  /// The letters on the page shown.
  final Set<String> here;

  /// The letter last jumped to.
  final String? picked;

  final ValueChanged<String> onJump;

  @override
  State<AzRail> createState() => _AzRailState();
}

class _AzRailState extends State<AzRail> {
  static const _bubble = 72.0;

  // The one finger being followed, and the letter it is on.
  int? _pointer;
  int? _index;

  int _at(PointerEvent event, double height) =>
      (event.localPosition.dy / height * azLetters.length).floor().clamp(
        0,
        azLetters.length - 1,
      );

  void _end({required bool jump}) {
    final index = _index;
    setState(() => _pointer = _index = null);
    if (jump && index != null) widget.onJump(azTarget(index, widget.present));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final index = _index;
    final under = index == null ? null : azTarget(index, widget.present);

    return SizedBox(
      width: AzRail.width,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: LayoutBuilder(
          builder: (context, box) {
            final cell = box.maxHeight / azLetters.length;
            return Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (_pointer != null) return;
                setState(() {
                  _pointer = e.pointer;
                  _index = _at(e, box.maxHeight);
                });
              },
              onPointerMove: (e) {
                if (e.pointer != _pointer) return;
                final next = _at(e, box.maxHeight);
                if (next != _index) setState(() => _index = next);
              },
              onPointerUp: (e) {
                if (e.pointer == _pointer) _end(jump: true);
              },
              onPointerCancel: (e) {
                if (e.pointer == _pointer) _end(jump: false);
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: index == null ? null : colors.surfaceRaised,
                      borderRadius: BorderRadius.circular(
                        AppSpacing.radiusPill,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final letter in azLetters)
                          Expanded(
                            child: _letter(
                              context,
                              letter,
                              cell,
                              under ?? widget.picked,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (under != null)
                    Positioned(
                      right: AzRail.width + 24,
                      top: (index! + 0.5) * cell - _bubble / 2,
                      child: Container(
                        key: const Key('az-bubble'),
                        width: _bubble,
                        height: _bubble,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.accent,
                          boxShadow: [
                            BoxShadow(
                              color: colors.shadowTint,
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Text(
                          under,
                          textScaler: TextScaler.noScaling,
                          style: AppText.of(
                            context,
                          ).label(size: 34, color: colors.onAccent),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _letter(
    BuildContext context,
    String letter,
    double cell,
    String? chosen,
  ) {
    final colors = AppColors.of(context);
    final present = widget.present.contains(letter);
    final selected = present && letter == chosen;
    final colour = selected
        ? colors.onAccent
        : !present
        ? colors.textMuted.withValues(alpha: 0.45)
        : widget.here.contains(letter)
        ? colors.accentHover
        : colors.textSecondary;
    final size = min(20.0, cell);

    return Semantics(
      key: Key('az-$letter'),
      button: true,
      enabled: present,
      label: 'Jump to $letter',
      onTap: present ? () => widget.onJump(letter) : null,
      excludeSemantics: true,
      child: Center(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: selected
              ? BoxDecoration(shape: BoxShape.circle, color: colors.accent)
              : null,
          // The strip has a fixed height to share out, so its letters don't
          // grow with the reader's text size.
          child: Text(
            letter,
            textScaler: TextScaler.noScaling,
            style: AppText.of(context)
                .label(size: min(12.0, cell * 0.75), color: colour)
                .copyWith(fontWeight: FontWeight.w700, height: 1),
          ),
        ),
      ),
    );
  }
}
