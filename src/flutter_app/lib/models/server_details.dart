// What the server says about one of its issues, and its answer about a device's
// files (v2.8 Item 4): the reply to POST /api/match.

class ServerDetails {
  const ServerDetails({
    required this.issueId,
    required this.series,
    this.number,
    this.title,
    this.publisher,
    this.year,
    this.pageCount,
    this.favorite = false,
    this.rating,
    this.queued = false,
    this.flagged = false,
    this.readStatus = 'unread',
    this.currentPage = 0,
    this.lastReadAt,
  });

  final int issueId;
  final String series;
  final String? number;
  final String? title;
  final String? publisher;
  final int? year;
  /// The server's own count, which can differ from the device's.
  final int? pageCount;
  final bool favorite;
  /// 1 to 5; null if not rated.
  final int? rating;
  /// In the reading queue.
  final bool queued;
  /// Flagged for review.
  final bool flagged;
  /// "unread", "reading" or "read".
  final String readStatus;
  final int currentPage;
  final DateTime? lastReadAt;

  factory ServerDetails.fromJson(Map<String, dynamic> json) {
    final readAt = json['last_read_at'] as String?;
    return ServerDetails(
      issueId: json['issue_id'] as int,
      series: json['series'] as String,
      number: json['number'] as String?,
      title: json['title'] as String?,
      publisher: json['publisher'] as String?,
      year: json['year'] as int?,
      pageCount: json['page_count'] as int?,
      favorite: json['favorites'] as bool? ?? false,
      rating: json['personal_rating'] as int?,
      queued: json['queued_for_reading'] as bool? ?? false,
      flagged: json['flagged_for_review'] as bool? ?? false,
      readStatus: json['read_status'] as String? ?? 'unread',
      currentPage: json['current_page'] as int? ?? 0,
      lastReadAt: readAt == null ? null : DateTime.tryParse(readAt),
    );
  }

  /// As the server sends it, which is also how it is saved.
  Map<String, dynamic> toJson() => {
        'issue_id': issueId,
        'series': series,
        'number': number,
        'title': title,
        'publisher': publisher,
        'year': year,
        'page_count': pageCount,
        'favorites': favorite,
        'personal_rating': rating,
        'queued_for_reading': queued,
        'flagged_for_review': flagged,
        'read_status': readStatus,
        'current_page': currentPage,
        'last_read_at': lastReadAt?.toIso8601String(),
      };
}

class MatchReply {
  const MatchReply({
    this.files = const {},
    this.issues = const [],
    this.complete = true,
  });

  /// The issue each matched fingerprint belongs to.
  final Map<String, int> files;
  /// The matched issues and those asked for by id that exist.
  final List<ServerDetails> issues;
  /// False while the server has comics still to be fingerprinted.
  final bool complete;

  factory MatchReply.fromJson(Map<String, dynamic> json) => MatchReply(
        files: (json['files'] as Map<String, dynamic>).cast<String, int>(),
        issues: [
          for (final issue in json['issues'] as List)
            ServerDetails.fromJson(issue as Map<String, dynamic>),
        ],
        complete: json['complete'] as bool,
      );
}
