// Grid + list cover card shared by Home strips, Browse and Folder view,
// matching the web library's card. Each caller maps its own source data
// (series-level /api/library or issue-level /api/home/strips cards) into this
// one small view-model.
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/series.dart';
import '../theme/tokens.dart';
import 'card_face.dart';

String? pagesWords(int? pages) => pages == null ? null : '$pages pages';

String? numberWords(String? number) =>
    number == null || number.isEmpty ? null : '#$number';

String issuesWords(int issues) => '$issues issue${issues == 1 ? '' : 's'}';

/// The count under a library card, as the web library words it.
String? libraryCount(Series series) {
  if (series.formatGroup == 'Singles') return pagesWords(series.pageCount);
  // One issue standing for itself in a queue, not a series of one.
  if (series.linkAsIssue) return numberWords(series.number);
  return issuesWords(series.issueCount);
}

/// The count under a home strip card, which is always one issue.
String? stripCount(Map<String, dynamic> card) =>
    card['format_group'] == 'Singles'
        ? pagesWords(card['page_count'] as int?)
        : numberWords(card['number'] as String?);

class CoverCardData {
  final String title;
  final String? year;
  final String? count; // "6 issues", "211 pages" or "#4"
  final String? coverUrl; // null = no cover (e.g. an empty folder tile)
  final String state; // 'unread' | 'progress' | 'read'
  final int progressPercent;
  final bool favourite;
  final int? rating;
  final List<String> genres;
  final int unreadCount; // 0 = no badge
  final String? summary; // list view only
  final String? credLabel; // list view only ("Publisher · Writer")
  final VoidCallback onTap;

  const CoverCardData({
    required this.title,
    this.year,
    this.count,
    required this.coverUrl,
    required this.state,
    this.progressPercent = 0,
    this.favourite = false,
    this.rating,
    this.genres = const [],
    this.unreadCount = 0,
    this.summary,
    this.credLabel,
    required this.onTap,
  });

  /// The year and count on one line, for list view.
  String get meta => [?year, ?count].join(' · ');
}

class CoverCard extends StatefulWidget {
  final CoverCardData data;
  const CoverCard({super.key, required this.data});

  /// The room the words take at normal text size, and what doesn't grow with it.
  static const _textHeight = 64.0;
  static const _spacing = 35.0;

  /// How tall a card [width] wide is, at the reader's text size.
  static double heightFor(BuildContext context, double width) =>
      width / AppSpacing.coverRatio +
      MediaQuery.textScalerOf(context).scale(_textHeight) +
      _spacing;

  @override
  State<CoverCard> createState() => _CoverCardState();
}

class _CoverCardState extends State<CoverCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final small =
        text.meta(size: 11, color: colors.cardMeta).copyWith(height: 1.3);
    final genre = d.genres.firstOrNull;
    final stars = d.rating ?? 0;

    return _Lift(
      hover: _hover,
      onHover: (hover) => setState(() => _hover = hover),
      child: CardFace(
        onTap: d.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: AppSpacing.coverRatio,
              child: _Cover(data: d, hover: _hover),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(5, 10, 5, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.title,
                      style: text
                          .label(
                              size: 12,
                              weight: FontWeight.w600,
                              color: colors.cardTitle)
                          .copyWith(height: 1.3),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // The rows sit at the foot, so they line up across a row of
                    // cards whatever the titles run to.
                    const Spacer(),
                    if (d.year != null || genre != null) ...[
                      const SizedBox(height: 5),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (d.year != null) Text(d.year!, style: small),
                          if (genre != null) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: _GenreRibbon(genre,
                                  read: d.state != 'unread'),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (d.count != null || stars > 0) ...[
                      const SizedBox(height: 5),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(d.count ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: small),
                          ),
                          if (stars > 0) _Stars(stars),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// A mouse lifts the card a little, as on the web.
class _Lift extends StatelessWidget {
  const _Lift(
      {required this.hover, required this.onHover, required this.child});

  final bool hover;
  final ValueChanged<bool> onHover;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: AnimatedContainer(
          duration: AppMotion.railDuration,
          curve: AppMotion.railCurve,
          transform:
              Matrix4.translationValues(0, hover ? -AppMotion.lift : 0, 0),
          child: child,
        ),
      );
}

// The cover and its marks, with the web's gold line round it under a mouse.
class _Cover extends StatelessWidget {
  const _Cover({required this.data, required this.hover, this.inList = false});

  final CoverCardData data;
  final bool hover;
  // A list row says how far in words, so its cover has no bar.
  final bool inList;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final blank = Container(
      color: colors.surfaceRaised,
      child: Icon(Icons.menu_book_outlined,
          color: colors.textMuted, size: inList ? 24 : 32),
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: hover ? Border.all(color: cardStarGold) : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (data.coverUrl == null)
            blank
          else
            CachedNetworkImage(
              imageUrl: data.coverUrl!,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              errorWidget: (_, _, _) => blank,
            ),
          if (data.favourite)
            const Positioned(left: 6, top: 6, child: FavouriteMark()),
          if (data.state == 'read')
            const Positioned(right: 6, top: 6, child: ReadMark()),
          if (data.state == 'progress' && !inList)
            Positioned(
              left: 28,
              right: 28,
              bottom: 9,
              child: CardProgress(data.progressPercent),
            ),
        ],
      ),
    );
  }
}

// The first genre, underlined blue while unread and green once begun.
class _GenreRibbon extends StatelessWidget {
  const _GenreRibbon(this.genre, {required this.read});

  final String genre;
  final bool read;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('genre-ribbon'),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
        // Square corners: Flutter won't round a box with a one-sided border.
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.4),
          border: Border(
            bottom: BorderSide(
              color:
                  read ? cardProgressGreen : AppColors.of(context).accent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          genre.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          // The ribbon's fill is dark in either theme.
          style: AppText.of(context)
              .meta(size: 10, color: const Color(0xFFF2F4F7))
              .copyWith(height: 1.3, letterSpacing: 0.4),
        ),
      );
}

class _Stars extends StatelessWidget {
  const _Stars(this.rating);

  final int rating;

  @override
  Widget build(BuildContext context) {
    final stars = Text(
      '★' * rating,
      style: const TextStyle(
          color: cardStarGold, fontSize: 11, height: 1.3, letterSpacing: 2),
    );
    if (Theme.of(context).brightness == Brightness.dark) return stars;
    // Gold can't be read on the light card without a fill behind it.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
      ),
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6), child: stars),
    );
  }
}

class CoverListRow extends StatefulWidget {
  final CoverCardData data;
  const CoverListRow({super.key, required this.data});

  @override
  State<CoverListRow> createState() => _CoverListRowState();
}

class _CoverListRowState extends State<CoverListRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final small = text.meta(size: 11, color: colors.cardMeta);
    final genres = d.genres.join(' · ');

    Widget line(String words, TextStyle style, {int maxLines = 1}) => Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(words,
              style: style,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis),
        );

    return _Lift(
      hover: _hover,
      onHover: (hover) => setState(() => _hover = hover),
      child: CardFace(
        onTap: d.onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: const Key('list-cover'),
                width: 96,
                height: 96 / AppSpacing.coverRatio,
                child: _Cover(data: d, hover: _hover, inList: true),
              ),
              Expanded(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        d.title,
                        style: text.label(
                            size: 12,
                            weight: FontWeight.w600,
                            color: colors.cardTitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      line(d.meta, small),
                      if (d.summary != null && d.summary!.isNotEmpty)
                        line(d.summary!, small, maxLines: 2),
                      if (genres.isNotEmpty)
                        line(genres, text.secondary(size: 12)),
                      if (d.credLabel != null && d.credLabel!.isNotEmpty)
                        line(d.credLabel!, small),
                      if (d.state == 'progress')
                        line('${d.progressPercent}% Read',
                            text.label(size: 12, color: colors.cardTitle)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
