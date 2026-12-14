import 'package:flutter_test/flutter_test.dart';
import 'package:digib00age/models/series.dart';

// Minimal GET /library card — only the fields Series.fromJson requires.
Map<String, dynamic> card({
  int issueCount = 3,
  int unread = 2,
  int read = 1,
  int reading = 0,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'series_anchor_id': 1,
      'series': 'Alpha',
      'issue_count': issueCount,
      'unread_count': unread,
      'read_count': read,
      'reading_count': reading,
      ...extra,
    };

void main() {
  group('Series list membership comes from the server flags', () {
    test('reads match_* from the response', () {
      // Issue 1 finished, issue 2 unread: not part-read, but still Reading
      // because the server says an issue is up next (the 7-vs-11 bug).
      final s = Series.fromJson(card(extra: {
        'match_unread': false,
        'match_reading': true,
        'match_read': true,
      }));
      expect(s.readingCount, 0);
      expect(s.matchReading, isTrue);
      expect(s.matchRead, isTrue);
      expect(s.matchUnread, isFalse);
    });

    test('server flags win over the counts', () {
      final s = Series.fromJson(card(read: 0, extra: {
        'match_unread': false,
        'match_reading': false,
        'match_read': true,
      }));
      expect(s.matchRead, isTrue); // counts alone would say false
    });

    test('older server without flags: falls back to the old count rules', () {
      final partRead = Series.fromJson(card(reading: 1, read: 0, unread: 2));
      expect(partRead.matchReading, isTrue);
      expect(partRead.matchRead, isFalse);
      expect(partRead.matchUnread, isFalse);

      final untouched = Series.fromJson(card(read: 0, unread: 3));
      expect(untouched.matchUnread, isTrue);
      expect(untouched.matchReading, isFalse);

      // Fallback Read uses the web's rule (any issue read), not "all read".
      final someRead = Series.fromJson(card(read: 1, unread: 2));
      expect(someRead.matchRead, isTrue);
    });
  });

  group('Series progress', () {
    test('is the server figure, which counts part-read issues', () {
      final s = Series.fromJson(card(issueCount: 4, read: 1, unread: 2, reading: 1,
          extra: {'progress_percent': 38}));
      expect(s.progressPercent, 38);
    });

    test('older server without the figure: finished issues only', () {
      final s = Series.fromJson(card(issueCount: 4, read: 1, unread: 3));
      expect(s.progressPercent, 25);
    });

    test('a single issue still goes by its own pages', () {
      final s = Series.fromJson(card(issueCount: 1, read: 0, unread: 0, reading: 1,
          extra: {
            'format_group': 'Singles',
            'page_count': 40,
            'current_page': 10,
            'progress_percent': 38,
          }));
      expect(s.progressPercent, 25);
    });
  });
}
