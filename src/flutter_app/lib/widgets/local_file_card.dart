// A device file in the grid, and in the list (v2.8 Item 2). Laid out as the
// library's cover cards are, with the file's name and where it is.
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../theme/tokens.dart';
import 'status_badge.dart';

const _unsupported = 'CBR not supported yet';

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

// A matched issue the server has as a favourite. On its own fill, so it reads
// over any cover and in either theme.
class _Favourite extends StatelessWidget {
  const _Favourite();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Favourite',
        container: true,
        child: Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.55),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.favorite, size: 12, color: Color(0xFFFF6B83)),
        ),
      );
}

class LocalFileCard extends StatelessWidget {
  const LocalFileCard({super.key, required this.file, required this.onTap});

  final LocalFile file;
  final VoidCallback onTap;

  /// The room the words under the cover take, at normal text size.
  static const textHeight = 76.0;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    return _dimmed(file, InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      child: Container(
        padding: const EdgeInsets.fromLTRB(3, 3, 3, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          border: Border.all(color: colors.cardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: AppSpacing.coverRatio,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppSpacing.radiusLg - 3),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    LocalCover(file.coverPath),
                    if (file.favorite)
                      const Positioned(left: 6, top: 6, child: _Favourite()),
                    if (file.readState == 'reading')
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(progressWords(file),
                              style:
                                  text.label(size: 11, color: Colors.white)),
                        ),
                      ),
                    if (file.readState == 'read')
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Semantics(
                          label: 'Read',
                          child: Container(
                            key: const Key('read-mark'),
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: colors.readGreen,
                              shape: BoxShape.circle,
                              border:
                                  Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                      ),
                    if (file.status case final status?)
                      Positioned(
                          right: 6, bottom: 6, child: StatusBadge(status)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(file.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.label(size: 13)),
            Text(file.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.meta(size: 11, color: colors.textSecondary)),
            Text(file.shortLocation,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.meta(size: 11, color: colors.textSecondary)),
            if (file.notSynced) const _NotSynced(),
            if (!file.supported)
              Text(_unsupported,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.label(size: 11)),
          ],
        ),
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
    final small = text.meta(color: colors.textSecondary);
    return _dimmed(file, Material(
      color: colors.surfaceCard,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        child: Container(
          padding: const EdgeInsets.fromLTRB(3, 3, 14, 3),
          decoration: BoxDecoration(
            border: Border.all(color: colors.cardBorder),
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: SizedBox(
                    width: 56, height: 84, child: LocalCover(file.coverPath)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(file.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.label()),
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
              const SizedBox(width: 12),
              Text(file.supported ? progressWords(file) : _unsupported,
                  style: text.label(size: 12)),
              const SizedBox(width: 16),
              // The mark's and the badge's room is kept, so that the words line
              // up.
              SizedBox(
                  width: 26,
                  child: file.favorite
                      ? const Center(child: _Favourite())
                      : null),
              switch (file.status) {
                final status? => StatusBadge(status),
                null => const SizedBox(width: 26),
              },
            ],
          ),
        ),
      ),
    ));
  }
}
