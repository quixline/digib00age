class Series {
  final int seriesAnchorId;
  final String name;
  final String? publisher;
  final int? year;
  final List<String> genres;
  final int issueCount;
  final int unreadCount;
  final int readCount;
  final int readingCount;

  /// The server's 0 to 100 for a series, part-read issues included; null from
  /// an older server.
  final int? seriesPercent;
  // Which of the nav rail's Unread / Reading / Read lists this series belongs
  // to — decided once, server-side (backend/series_order.py
  // series_status_flags, returned on every GET /library card), so this app and
  // the web app can't drift apart. See fromJson for the older-server fallback.
  final bool matchUnread;
  final bool matchReading;
  final bool matchRead;
  final bool favorites;
  final bool flagged; // any issue flagged for review
  final int? personalRating;
  final String coverPath; // e.g. "/api/cover/42"
  final String formatGroup; // "Series" or "Singles"
  final String? summary;
  final int? pageCount; // singles only
  final int currentPage; // singles only — page-level reading position
  final List<String> writers;
  // A card standing for one issue (a queue), and that issue's number.
  final bool linkAsIssue;
  final String? number;

  // For the sort bar (v2.18 Item 7), as the Desktop Reader reads them: the
  // formats among its issues, its latest issue's year and month, and when it
  // came into the library.
  final List<String> formats;
  final int? latestYear;
  final int? latestMonth;
  final DateTime? addedAt;

  /// How well a search matched it, the best lowest; null outside a search.
  final int? searchRank;

  const Series({
    required this.seriesAnchorId,
    required this.name,
    this.publisher,
    this.year,
    required this.genres,
    required this.issueCount,
    required this.unreadCount,
    required this.readCount,
    required this.readingCount,
    required this.matchUnread,
    required this.matchReading,
    required this.matchRead,
    required this.favorites,
    this.flagged = false,
    this.personalRating,
    required this.coverPath,
    required this.formatGroup,
    this.summary,
    this.pageCount,
    this.currentPage = 0,
    required this.writers,
    this.linkAsIssue = false,
    this.number,
    this.seriesPercent,
    this.formats = const [],
    this.latestYear,
    this.latestMonth,
    this.addedAt,
    this.searchRank,
  });

  factory Series.fromJson(Map<String, dynamic> json) {
    final issueCount = json['issue_count'] as int? ?? 0;
    final unreadCount = json['unread_count'] as int? ?? 0;
    final readCount = json['read_count'] as int? ?? 0;
    final readingCount = json['reading_count'] as int? ?? 0;
    return Series(
      seriesAnchorId: json['series_anchor_id'] as int,
      name: json['series'] as String,
      publisher: json['publisher'] as String?,
      year: json['year'] as int?,
      genres: List<String>.from(json['genres'] as List? ?? []),
      issueCount: issueCount,
      unreadCount: unreadCount,
      readCount: readCount,
      readingCount: readingCount,
      // Fallback only for a server that predates the flags (it can't know
      // about "up next", so Reading is just part-read there).
      matchUnread: json['match_unread'] as bool? ?? (unreadCount == issueCount),
      matchReading: json['match_reading'] as bool? ?? (readingCount > 0),
      matchRead: json['match_read'] as bool? ?? (readCount > 0),
      favorites: json['favorites'] as bool? ?? false,
      flagged: json['flagged_for_review'] as bool? ?? false,
      personalRating: json['personal_rating'] as int?,
      coverPath: json['cover_path'] as String? ?? '',
      formatGroup: json['format_group'] as String? ?? 'Series',
      summary: json['summary'] as String?,
      pageCount: json['page_count'] as int?,
      currentPage: json['current_page'] as int? ?? 0,
      writers: List<String>.from(json['writers'] as List? ?? []),
      linkAsIssue: json['link_as_issue'] as bool? ?? false,
      number: json['number'] as String?,
      seriesPercent: json['progress_percent'] as int?,
      formats: [
        for (final f in json['formats'] as List? ?? const [])
          if (f is String && f.isNotEmpty) f
      ],
      latestYear: _whole(json['latest_year']) ?? _whole(json['year']),
      latestMonth: _whole(json['latest_month']) ?? _whole(json['month']),
      addedAt: switch (json['date_added']) {
        final String v => DateTime.tryParse(v),
        _ => null,
      },
      searchRank: _whole(json['search_rank']),
    );
  }

  // Mirrors frontend/js/app.js's seriesReadState() so the app and web UI
  // agree on what counts as "unread" / "progress" / "read" for a series.
  String get readState {
    if (issueCount > 0 && readCount == issueCount) return 'read';
    if (readCount > 0 || readingCount > 0) return 'progress';
    return 'unread';
  }

  // Mirrors cardPercent() in frontend/js/coverMarks.js: a Singles card goes by
  // its pages; a series by the server's figure, or its finished issues if the
  // server has none.
  int get progressPercent {
    if (formatGroup == 'Singles' && pageCount != null && pageCount! > 0) {
      return ((currentPage / pageCount!) * 100).round().clamp(0, 100);
    }
    return seriesPercent ??
        (issueCount == 0 ? 0 : ((readCount / issueCount) * 100).round());
  }
}

int? _whole(Object? v) => v is int ? v : null;
