// What a comic says about itself in its ComicInfo.xml (v2.18 Item 6), read on
// the device so that a file the server doesn't have still has an issue page.
//
// The file comes from inside an archive anyone could have made, so it is read
// with care: only a small file, no DTD or entities of its own (one that has
// either is refused whole), only the plain fields below, each cut to a sensible
// length. Nothing in it is ever fetched, run or shown as anything but text.
import 'dart:convert';
import 'dart:typed_data';

/// A ComicInfo.xml bigger than this isn't read. Real ones are a few kilobytes.
const maxComicInfoBytes = 1024 * 1024;

/// The longest the Summary is kept, and any other field.
const _maxSummary = 20000;
const _maxField = 1000;
const _maxGenres = 50;

class ComicInfo {
  const ComicInfo({
    this.series,
    this.number,
    this.title,
    this.volume,
    this.publisher,
    this.year,
    this.format,
    this.genres = const [],
    this.writer,
    this.artist,
    this.summary,
    this.ageRating,
    this.language,
    this.pageCount,
  });

  final String? series;
  final String? number;
  final String? title;
  final int? volume;
  final String? publisher;
  final int? year;
  final String? format;
  final List<String> genres;
  final String? writer;
  /// The penciller, as the server calls the artist.
  final String? artist;
  final String? summary;
  final String? ageRating;
  /// As written, usually an ISO code such as "en".
  final String? language;
  final int? pageCount;

  bool get isEmpty =>
      series == null &&
      number == null &&
      title == null &&
      publisher == null &&
      year == null &&
      format == null &&
      genres.isEmpty &&
      writer == null &&
      artist == null &&
      summary == null;

  /// "Judge Dredd: The Cursed Earth #1", or what there is of it; null with no
  /// series or title.
  String? get displayTitle {
    final name = [
      ?series,
      if (title != series) ?title,
    ].join(series != null && title != null && title != series ? ': ' : '');
    if (name.isEmpty) return null;
    return number == null ? name : '$name #$number';
  }

  Map<String, Object?> toJson() => {
        'series': ?series,
        'number': ?number,
        'title': ?title,
        'volume': ?volume,
        'publisher': ?publisher,
        'year': ?year,
        'format': ?format,
        if (genres.isNotEmpty) 'genres': genres,
        'writer': ?writer,
        'artist': ?artist,
        'summary': ?summary,
        'age_rating': ?ageRating,
        'language': ?language,
        'page_count': ?pageCount,
      };

  /// What [toJson] saved. Anything of the wrong kind is left out.
  factory ComicInfo.fromJson(Map<String, Object?> json) {
    String? s(String key) => switch (json[key]) {
          final String v when v.isNotEmpty => v,
          _ => null,
        };
    int? n(String key) => switch (json[key]) { final int v => v, _ => null };
    return ComicInfo(
      series: s('series'),
      number: s('number'),
      title: s('title'),
      volume: n('volume'),
      publisher: s('publisher'),
      year: n('year'),
      format: s('format'),
      genres: [
        for (final g in json['genres'] as List? ?? const [])
          if (g is String && g.isNotEmpty) g,
      ],
      writer: s('writer'),
      artist: s('artist'),
      summary: s('summary'),
      ageRating: s('age_rating'),
      language: s('language'),
      pageCount: n('page_count'),
    );
  }
}

final _declaration = RegExp(r'<!(DOCTYPE|ENTITY)', caseSensitive: false);
// The file is read in one pass. These are only ever tried at one place, never
// looking ahead for an ending that may not be there: a pattern that did, tried
// from every "<" of a crafted file, held the app for minutes.
final _open = RegExp(r'<([A-Za-z][\w.-]*)(?=[\s>])');
final _close = RegExp(r'</([A-Za-z][\w.-]*)\s*>');
final _wordCharacter = RegExp(r'\w');
const _fields = {
  'Series', 'Number', 'Title', 'Volume', 'Publisher', 'Year', 'Format', //
  'Genre', 'Writer', 'Penciller', 'Summary', 'AgeRating', 'LanguageISO',
  'PageCount',
};
final _reference = RegExp(r'&(#x[0-9A-Fa-f]{1,6}|#[0-9]{1,7}|lt|gt|amp|quot|apos);');

/// What [bytes], a ComicInfo.xml, says; null if it isn't one, is too big, or
/// declares a DTD or entities. Never throws.
ComicInfo? parseComicInfo(Uint8List bytes) {
  if (bytes.length > maxComicInfoBytes) return null;
  try {
    final xml = utf8.decode(bytes, allowMalformed: true);
    if (_declaration.hasMatch(xml)) return null;
    final body = _insideRoot(_between(xml, '<!--', '-->', (_) => ''));
    if (body == null) return null;
    final fields = _fieldsOf(body);
    int? number(String key) {
      final v = int.tryParse(fields[key] ?? '');
      return v != null && v > 0 && v < 100000 ? v : null;
    }

    final info = ComicInfo(
      series: fields['Series'],
      number: fields['Number'],
      title: fields['Title'],
      volume: number('Volume'),
      publisher: fields['Publisher'],
      year: number('Year'),
      format: fields['Format'],
      genres: [
        for (final g in (fields['Genre'] ?? '').split(','))
          if (g.trim().isNotEmpty) g.trim(),
      ].take(_maxGenres).toList(),
      writer: fields['Writer'],
      artist: fields['Penciller'],
      summary: fields['Summary'],
      ageRating: switch (fields['AgeRating']) {
        null || 'Unknown' => null,
        final rating => rating,
      },
      language: fields['LanguageISO'],
      pageCount: number('PageCount'),
    );
    return info.isEmpty ? null : info;
  } catch (_) {
    return null;
  }
}

// [text] with each stretch from [open] to the next [close] given to [inside],
// and the text between them to [outside].
String _between(String text, String open, String close,
    String Function(String) inside, [String Function(String)? outside]) {
  final out = StringBuffer();
  String between(String s) => outside == null ? s : outside(s);
  var done = 0;
  while (true) {
    final start = text.indexOf(open, done);
    final end = start < 0 ? -1 : text.indexOf(close, start + open.length);
    if (end < 0) {
      out.write(between(text.substring(done)));
      return out.toString();
    }
    out
      ..write(between(text.substring(done, start)))
      ..write(inside(text.substring(start + open.length, end)));
    done = end + close.length;
  }
}

// What is between the ComicInfo tags, or null if there are none.
String? _insideRoot(String xml) {
  const open = '<ComicInfo';
  const close = '</ComicInfo';
  var start = xml.indexOf(open);
  while (start >= 0 && xml.startsWith(_wordCharacter, start + open.length)) {
    start = xml.indexOf(open, start + 1);
  }
  final from = start < 0 ? -1 : xml.indexOf('>', start);
  if (from < 0) return null;
  var end = xml.lastIndexOf(close);
  while (end > from) {
    if (_nameAt(_close, xml, end) == 'ComicInfo') {
      return xml.substring(from + 1, end);
    }
    end = xml.lastIndexOf(close, end - 1);
  }
  return null;
}

String? _nameAt(RegExp tag, String text, int index) =>
    tag.matchAsPrefix(text, index)?.group(1);

// The text of each known field in [body]. The first of a field that says
// anything counts, as the server reads it.
Map<String, String> _fieldsOf(String body) {
  // Where each name is last closed, so that an ending is only looked for when
  // there is one.
  final lastClose = <String, int>{};
  for (var i = body.indexOf('</'); i >= 0; i = body.indexOf('</', i + 2)) {
    final name = _nameAt(_close, body, i);
    if (name != null) lastClose[name] = i;
  }
  final fields = <String, String>{};
  var tagEnd = -1;
  var i = body.indexOf('<');
  while (i >= 0) {
    var next = i + 1;
    final name = _nameAt(_open, body, i);
    if (name != null) {
      if (tagEnd < i) tagEnd = body.indexOf('>', i);
      if (tagEnd < 0) break;
      if (body[tagEnd - 1] != '/' && (lastClose[name] ?? -1) > tagEnd) {
        var end = body.indexOf('</$name', tagEnd);
        while (_nameAt(_close, body, end) != name) {
          end = body.indexOf('</$name', end + 1);
        }
        if (_fields.contains(name) && !fields.containsKey(name)) {
          final value = _text(body.substring(tagEnd + 1, end),
              name == 'Summary' ? _maxSummary : _maxField);
          if (value.isNotEmpty) fields[name] = value;
        }
        next = end + 2;
      }
    }
    i = body.indexOf('<', next);
  }
  return fields;
}

// An element's text: its CDATA as written, any tags inside dropped, the five
// named references and numbered ones read, the rest left as typed.
String _text(String raw, int most) {
  final text = _between(raw, '<![CDATA[', ']]>', (s) => s, _plain).trim();
  if (text.length <= most) return text;
  // Not through the middle of a character that takes two units: half of one
  // can't be drawn.
  final last = text.codeUnitAt(most - 1);
  return text.substring(
      0, last >= 0xD800 && last <= 0xDBFF ? most - 1 : most);
}

String _plain(String raw) =>
    _between(raw, '<', '>', (_) => '').replaceAllMapped(_reference, (m) {
      final ref = m.group(1)!;
      switch (ref) {
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'amp':
          return '&';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
      }
      final code = ref.startsWith('#x')
          ? int.tryParse(ref.substring(2), radix: 16)
          : int.tryParse(ref.substring(1));
      if (code == null || code == 0 || code > 0x10FFFF ||
          (code >= 0xD800 && code <= 0xDFFF)) {
        return m.group(0)!;
      }
      return String.fromCharCode(code);
    });

/// Whether an archive entry is a comic's ComicInfo.xml, wherever in it.
bool isComicInfoName(String name) {
  final base = name.split('/').last.split(r'\').last;
  return base.toLowerCase() == 'comicinfo.xml';
}

/// The one to read of several: the one nearest the top.
T? pickComicInfo<T>(Iterable<T> entries, String Function(T) nameOf) {
  T? best;
  var depth = 1 << 30;
  for (final e in entries) {
    final name = nameOf(e);
    if (!isComicInfoName(name)) continue;
    final d = '/'.allMatches(name.replaceAll(r'\', '/')).length;
    if (d < depth) {
      best = e;
      depth = d;
    }
  }
  return best;
}
