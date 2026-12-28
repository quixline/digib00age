// Grid + list cover card shared by Home strips, Browse and Folder view,
// matching the desktop reader's and the web's card. Each caller maps its own source data
// (series-level /api/library or issue-level /api/home/strips cards) into this
// one small view-model.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/series.dart';
import '../theme/tokens.dart';
import 'card_face.dart';
import '../services/server_images.dart';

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

/// A library or search card for [s].
CoverCardData seriesCard(
  Series s, {
  required String baseUrl,
  required VoidCallback onTap,
  bool ringed = false,
}) {
  return CoverCardData(
    title: s.name,
    year: s.year?.toString(),
    count: libraryCount(s),
    coverUrl: '$baseUrl${s.coverPath}',
    state: s.readState,
    progressPercent: s.progressPercent,
    favourite: s.favorites,
    flagged: s.flagged,
    unreadCount: s.formatGroup == 'Singles' ? 0 : s.unreadCount,
    summary: s.summary,
    genres: s.genres,
    rating: s.personalRating,
    credLabel: [
      ?s.publisher,
      if (s.writers.isNotEmpty) s.writers.first,
    ].join(' · '),
    ringed: ringed,
    onTap: onTap,
  );
}

/// "1 Title", "1,204 Titles".
String titlesWords(int n) {
  final figure = n.toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'),
        (m) => ',',
      );
  return '$figure Title${n == 1 ? '' : 's'}';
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
  final bool flagged;
  final int? rating;
  final List<String> genres;
  final int unreadCount; // 0 = no badge
  final String? summary; // list view only
  final String? credLabel; // list view only ("Publisher · Writer")
  final bool strip; // a Home strip's card says only "count · year"
  final VoidCallback onTap;
  final bool ringed; // the card the A-Z side bar has just gone to

  const CoverCardData({
    required this.title,
    this.year,
    this.count,
    required this.coverUrl,
    required this.state,
    this.progressPercent = 0,
    this.favourite = false,
    this.flagged = false,
    this.rating,
    this.genres = const [],
    this.unreadCount = 0,
    this.summary,
    this.credLabel,
    this.strip = false,
    required this.onTap,
    this.ringed = false,
  });

  /// The count and year on one line, for list view and Home strips.
  String get meta => [?count, ?year].join(' · ');
}

class CoverCard extends StatefulWidget {
  final CoverCardData data;
  const CoverCard({super.key, required this.data});

  /// The room the words take at normal text size, and what doesn't grow with it.
  static const _textHeight = 68.0;
  static const _spacing = 15.0;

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
    final small = text.meta(color: colors.textSecondary).copyWith(height: 1.3);
    final line = d.strip
        ? d.meta
        : [?d.year, ?d.genres.firstOrNull].join(' · ');
    final stars = d.strip ? 0 : d.rating ?? 0;

    return _Lift(
      hover: _hover,
      onHover: (hover) => setState(() => _hover = hover),
      child: GridFace(
        onTap: d.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CoverBox(
              key: const Key('grid-cover'),
              child: _Cover(data: d),
            ),
            const SizedBox(height: 8),
            Text(
              d.title,
              style: text.label(size: 13.5).copyWith(height: 1.25),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (line.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small,
              ),
            ],
            if (!d.strip && (d.count != null || stars > 0)) ...[
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      d.count ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                  ),
                  if (stars > 0) _Stars(stars),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// A mouse lifts the card a little, as on the web.
class _Lift extends StatelessWidget {
  const _Lift({
    required this.hover,
    required this.onHover,
    required this.child,
  });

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
      transform: Matrix4.translationValues(0, hover ? -AppMotion.lift : 0, 0),
      child: child,
    ),
  );
}

// The cover and its marks.
class _Cover extends StatelessWidget {
  const _Cover({required this.data, this.inList = false});

  final CoverCardData data;
  final bool inList;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final blank = Container(
      color: colors.surfaceRaised,
      child: Icon(Icons.menu_book_outlined, color: colors.textMuted, size: 32),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (data.coverUrl == null)
          blank
        else
          CachedNetworkImage(
            imageUrl: data.coverUrl!,
            cacheManager: serverCoverCache,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorWidget: (_, _, _) => blank,
          ),
        ...coverMarks(
          favourite: data.favourite,
          flagged: data.flagged,
          // A list row has a bar down its side instead.
          percent: inList ? null : barPercent(data.state, data.progressPercent),
        ),
        // A grid rings the cover; a list rings the whole row.
        if (data.ringed && !inList) const _Ring(),
      ],
    );
  }
}

/// The outline round the card the A-Z side bar has gone to.
class _Ring extends StatelessWidget {
  const _Ring({this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const Key('az-ring'),
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border.all(color: AppColors.of(context).accent, width: 3),
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
    ),
    child: child,
  );
}

class _Stars extends StatelessWidget {
  const _Stars(this.rating);

  final int rating;

  @override
  Widget build(BuildContext context) => Text(
    '★' * rating,
    style: const TextStyle(
      color: AppMarks.star,
      fontSize: 12,
      height: 1.3,
      letterSpacing: 1,
    ),
  );
}

class CoverListRow extends StatelessWidget {
  final CoverCardData data;
  const CoverListRow({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final d = data;
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final small = text.meta(size: 12.5, color: colors.textSecondary);
    final genres = d.genres.join(' · ');
    final stars = d.rating ?? 0;

    Widget line(String words, TextStyle style, {int maxLines = 1}) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        words,
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final row = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RowStripe(d.state, percent: d.progressPercent),
          SizedBox(
            key: const Key('list-cover'),
            width: RowFace.coverWidth,
            height: RowFace.coverHeight,
            child: _Cover(data: d, inList: true),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          d.title,
                          style: text.label(size: 15),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (stars > 0) ...[
                        const SizedBox(width: 10),
                        _Stars(stars),
                      ],
                    ],
                  ),
                  if (d.meta.isNotEmpty) line(d.meta, small),
                  if (d.summary != null && d.summary!.isNotEmpty)
                    line(d.summary!, text.secondary(size: 13), maxLines: 2),
                  if (genres.isNotEmpty) line(genres, small),
                  if (d.credLabel != null && d.credLabel!.isNotEmpty)
                    line(d.credLabel!, small),
                  if (d.state == 'progress')
                    line('${d.progressPercent}% Read', small),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return RowFace(
      onTap: d.onTap,
      dimmed: d.state == 'read',
      child: d.ringed ? _Ring(child: row) : row,
    );
  }
}
