import 'server_details.dart';

/// A writer or artist. [id] is the server's person, which a link to their comics
/// needs; a name only the file has is just words.
class Credit {
  const Credit(this.id, this.name);

  final int? id;
  final String name;

  /// The people listed, or the file's own words where the issue hasn't been
  /// matched to any yet.
  static List<Credit> from(Object? people, Object? words) {
    final listed = [
      for (final person in people as List? ?? const [])
        if (person case {'name': final String name} when name.isNotEmpty)
          Credit(person['person_id'] as int?, name),
    ];
    if (listed.isNotEmpty || words is! String || words.isEmpty) return listed;
    return [Credit(null, words)];
  }
}

class Issue {
  final int id;
  final String series;
  final int? volume;
  final String? number;
  final String? title;
  final int? year;
  final int? month;
  final String? publisher;
  final String? format;
  final String formatGroup;
  final String? summary;
  final String? storyArc;
  final int? storyArcNumber;
  final String? writer;
  final String? penciller;
  final List<Credit> writers;
  final List<Credit> pencillers;
  /// How many issues the series says it has, if it says.
  final int? count;
  final String? inker;
  final String? colorist;
  final String? letterer;
  final String? coverArtist;
  final String? characters;
  final String? teams;
  final String? locations;
  final List<String> genres;
  final String? ageRating;
  final String? language;
  final bool blackAndWhite;
  final int? pageCount;
  final String coverPath;
  final String readStatus;
  final int currentPage;
  final int? nextIssueId;
  final int? prevIssueId;
  final bool favorites;
  final bool flagged; // for review
  /// In the reading queue (v2.18 Item 3).
  final bool queued;
  final int? personalRating;

  /// As the server sent it, so that it can be kept and shown again offline
  /// (v2.18 Item 6). Null for one made here.
  final Map<String, dynamic>? json;

  const Issue({
    required this.id,
    required this.series,
    this.volume,
    this.number,
    this.title,
    this.year,
    this.month,
    this.publisher,
    this.format,
    required this.formatGroup,
    this.summary,
    this.storyArc,
    this.storyArcNumber,
    this.writer,
    this.penciller,
    this.writers = const [],
    this.pencillers = const [],
    this.count,
    this.inker,
    this.colorist,
    this.letterer,
    this.coverArtist,
    this.characters,
    this.teams,
    this.locations,
    required this.genres,
    this.ageRating,
    this.language,
    required this.blackAndWhite,
    this.pageCount,
    required this.coverPath,
    required this.readStatus,
    required this.currentPage,
    this.nextIssueId,
    this.prevIssueId,
    required this.favorites,
    this.flagged = false,
    this.queued = false,
    this.personalRating,
    this.json,
  });

  /// What the server last said in its answer about a matched file, for a page
  /// shown offline with nothing better kept (v2.18 Item 6).
  factory Issue.fromServerDetails(ServerDetails d) => Issue(
        id: d.issueId,
        series: d.series,
        number: d.number,
        title: d.title,
        year: d.year,
        publisher: d.publisher,
        formatGroup: 'Series',
        genres: const [],
        blackAndWhite: false,
        pageCount: d.pageCount,
        coverPath: '',
        readStatus: d.readStatus,
        currentPage: d.currentPage,
        favorites: d.favorite,
        flagged: d.flagged,
        queued: d.queued,
        personalRating: d.rating,
      );

  factory Issue.fromJson(Map<String, dynamic> json) {
    return Issue(
      id: json['id'] as int,
      series: json['series'] as String,
      volume: json['volume'] as int?,
      number: json['number'] as String?,
      title: json['title'] as String?,
      year: json['year'] as int?,
      month: json['month'] as int?,
      publisher: json['publisher'] as String?,
      format: json['format'] as String?,
      formatGroup: json['format_group'] as String? ?? 'Series',
      summary: json['summary'] as String?,
      storyArc: json['story_arc'] as String?,
      storyArcNumber: json['story_arc_number'] as int?,
      writer: json['writer'] as String?,
      penciller: json['penciller'] as String?,
      writers: Credit.from(json['writers'], json['writer']),
      pencillers: Credit.from(json['pencillers'], json['penciller']),
      count: json['count'] as int?,
      inker: json['inker'] as String?,
      colorist: json['colorist'] as String?,
      letterer: json['letterer'] as String?,
      coverArtist: json['cover_artist'] as String?,
      characters: json['characters'] as String?,
      teams: json['teams'] as String?,
      locations: json['locations'] as String?,
      genres: List<String>.from(json['genres'] as List? ?? []),
      ageRating: json['age_rating'] as String?,
      language: json['language'] as String?,
      blackAndWhite: json['black_and_white'] as bool? ?? false,
      pageCount: json['page_count'] as int?,
      coverPath: json['cover_path'] as String? ?? '',
      readStatus: json['read_status'] as String? ?? 'unread',
      currentPage: json['current_page'] as int? ?? 0,
      nextIssueId: json['next_issue_id'] as int?,
      prevIssueId: json['prev_issue_id'] as int?,
      favorites: json['favorites'] as bool? ?? false,
      flagged: json['flagged_for_review'] as bool? ?? false,
      queued: json['queued_for_reading'] as bool? ?? false,
      personalRating: json['personal_rating'] as int?,
      json: json,
    );
  }

  String get displayTitle {
    if (number != null && number!.isNotEmpty) return '#$number';
    return title ?? series;
  }
}
