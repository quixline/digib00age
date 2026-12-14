// A device file in the grid, and in the list (v2.8 Item 2). Laid out as the
// library's cover cards are, with the file's name and where it is.
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../services/unreadable_wording.dart';
import '../theme/tokens.dart';
import 'card_face.dart';
import 'status_badge.dart';

/// What a card says of a file the app can't read: why, or that it is still
/// looking (v2.9 Item 5).
String unreadableLine(LocalFile file) => file.unreadable == null
    ? 'Checking…'
    : wordingFor(file.unreadable!).short;

// A card for a file the app can't read is dimmed.
Widget _dimmed(LocalFile file, Widget child) =>
    file.supported ? child : Opacity(opacity: 0.45, child: child);

/// "42% Read", "Read" or "Unread".
String progressWords(LocalFile file) => switch (file.readState) {
      'read' => 'Read',
      'reading' => '${file.progressPercent}% Read',
      _ => 'Unread',
    };

/// The saved cover, or a plain stand-in until there is one.
class LocalCover extends StatelessWidget {
  const LocalCover(this.path, {super.key});

  final String? path;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final blank = Container(
      color: colors.surfaceRaised,
      alignment: Alignment.center,
      child: Icon(Icons.menu_book_outlined, color: colors.textMuted),
    );
    final cover = path;
    if (cover == null) return blank;
    return Image.file(File(cover),
        fit: BoxFit.cover, errorBuilder: (_, _, _) => blank);
  }
}

class _NotSynced extends StatelessWidget {
  const _NotSynced();

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    return Text('Not synced',
        maxLines: 1,
        style: AppText.of(context).label(
            size: 11,
            // Amber can't be read on the light theme's pale surfaces.
            color: light ? const Color(0xFF8A5300) : Colors.amber));
  }
}

class LocalFileCard extends StatelessWidget {
  const LocalFileCard({super.key, required this.file, required this.onTap});

  final LocalFile file;
  final VoidCallback onTap;

  /// The room the words take at normal text size, and the space round them.
  static const _textHeight = 68.0;
  static const _spacing = 26.0;

  /// How tall a card [width] wide is, at the reader's text size.
  static double heightFor(BuildContext context, double width) =>
      width / AppSpacing.coverRatio +
      MediaQuery.textScalerOf(context).scale(_textHeight) +
      _spacing;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final small = text.meta(size: 11, color: colors.cardMeta);
    Widget line(String words, TextStyle style) => Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(words,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        );
    return _dimmed(
        file,
        CardFace(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: AppSpacing.coverRatio,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    LocalCover(file.coverPath),
                    // No flag: the status badge has that corner.
                    ...coverMarks(
                        favourite: file.favorite,
                        percent: barPercent(
                            file.readState, file.progressPercent)),
                    if (file.status case final status?)
                      Positioned(
                          right: 6, bottom: 6, child: StatusBadge(status)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 10, 5, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(file.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.label(
                            size: 12,
                            weight: FontWeight.w600,
                            color: colors.cardTitle)),
                    line(file.fileName, small),
                    line(file.shortLocation, small),
                    if (file.notSynced) const _NotSynced(),
                    if (!file.supported)
                      line(unreadableLine(file),
                          text.label(size: 11, color: colors.cardTitle)),
                  ],
                ),
              ),
            ],
          ),
        ));
  }
}

class LocalFileRow extends StatelessWidget {
  const LocalFileRow({super.key, required this.file, required this.onTap});

  final LocalFile file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final small = text.meta(size: 11, color: colors.cardMeta);
    return _dimmed(
        file,
        CardFace(
          onTap: onTap,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RowStripe(file.readState),
                SizedBox(
                  key: const Key('list-cover'),
                  width: 64,
                  height: 96,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      LocalCover(file.coverPath),
                      ...coverMarks(favourite: file.favorite),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(file.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.label(
                                size: 12,
                                weight: FontWeight.w600,
                                color: colors.cardTitle)),
                        Text(file.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: small),
                        Text(file.shortLocation,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: small),
                        if (file.notSynced) const _NotSynced(),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Center(
                  child: Text(
                      file.supported
                          ? progressWords(file)
                          : unreadableLine(file),
                      style: text.label(size: 12, color: colors.cardTitle)),
                ),
                const SizedBox(width: 16),
                // The badge's room is kept, so that the words line up.
                Center(
                  child: switch (file.status) {
                    final status? => StatusBadge(status),
                    null => const SizedBox(width: 26),
                  },
                ),
                const SizedBox(width: 14),
              ],
            ),
          ),
        ));
  }
}
