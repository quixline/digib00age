// The basic sort bar's rules (v2.18 Item 7): what each sort orders by, what
// Favourites, Format, Genre and Year keep, and the chips. The Desktop Reader's
// organising bar (organise.ts, localsort.ts) is the model for meaning and
// words. The server screens sort the library's cards; Local files sorts the
// files on this tablet by what their ComicInfo.xml says (v2.18 Item 6).
import 'dart:convert';

import '../models/local_file.dart';
import '../models/series.dart';

enum SortKey { alpha, newest, recent, read, added, year }

class SortChoice {
  const SortChoice(this.key, this.label);
  final SortKey key;
  final String label;
}

/// A search's cards as the web and the Desktop Reader list them (v2.18
/// Item 10): the best match first, A to Z within it.
List<Series> bestMatchFirst(List<Series> cards) {
  final named = organiseSeries(cards, SortSetting.serverStart);
  final place = {for (var i = 0; i < named.length; i++) named[i]: i};
  return [...named]..sort((a, b) {
      final rank = (a.searchRank ?? 0).compareTo(b.searchRank ?? 0);
      return rank != 0 ? rank : place[a]!.compareTo(place[b]!);
    });
}

/// The server screens' sorts, as the Desktop Reader's bar has them.
const serverSorts = [
  SortChoice(SortKey.alpha, 'A–Z'),
  SortChoice(SortKey.newest, 'Newest'),
  SortChoice(SortKey.recent, 'Recent'),
];

/// Local files' sorts.
const localSorts = [
  SortChoice(SortKey.alpha, 'A–Z'),
  SortChoice(SortKey.read, 'Recently read'),
  SortChoice(SortKey.added, 'Recently added'),
  SortChoice(SortKey.year, 'Year'),
];

enum SortChip { favourites, format, genre, year }

/// What the bar is set to. A filter not in use is empty or false.
class SortSetting {
  const SortSetting({
    required this.sort,
    this.desc = false,
    this.favourites = false,
    this.format = '',
    this.genre = '',
    this.year = '',
  });

  final SortKey sort;

  /// High to low.
  final bool desc;
  final bool favourites;
  final String format;
  final String genre;
  final String year;

  /// The server screens start at A to Z.
  static const serverStart = SortSetting(sort: SortKey.alpha);

  /// Local files start as the page has always listed them: the last read
  /// first.
  static const localStart = SortSetting(sort: SortKey.read, desc: true);

  SortSetting copyWith({
    SortKey? sort,
    bool? desc,
    bool? favourites,
    String? format,
    String? genre,
    String? year,
  }) =>
      SortSetting(
        sort: sort ?? this.sort,
        desc: desc ?? this.desc,
        favourites: favourites ?? this.favourites,
        format: format ?? this.format,
        genre: genre ?? this.genre,
        year: year ?? this.year,
      );

  /// One chip for each filter in use, in the bar's order.
  List<({SortChip chip, String label})> get chips => [
        if (favourites) (chip: SortChip.favourites, label: 'Favourites'),
        if (format.isNotEmpty) (chip: SortChip.format, label: 'Format: $format'),
        if (genre.isNotEmpty) (chip: SortChip.genre, label: 'Genre: $genre'),
        if (year.isNotEmpty) (chip: SortChip.year, label: 'Year: $year'),
      ];

  SortSetting without(SortChip chip) => switch (chip) {
        SortChip.favourites => copyWith(favourites: false),
        SortChip.format => copyWith(format: ''),
        SortChip.genre => copyWith(genre: ''),
        SortChip.year => copyWith(year: ''),
      };

  /// Clear all: the filters go, the sort stays.
  SortSetting get cleared => SortSetting(sort: sort, desc: desc);

  String toJsonText() => jsonEncode({
        'sort': sort.name,
        'desc': desc,
        'favourites': favourites,
        'format': format,
        'genre': genre,
        'year': year,
      });

  /// [saved] read back for a screen with [sorts]; anything not understood is
  /// [start].
  static SortSetting fromJsonText(
      String? saved, List<SortChoice> sorts, SortSetting start) {
    if (saved == null) return start;
    try {
      final data = jsonDecode(saved);
      if (data is! Map) return start;
      final sort = sorts
          .where((s) => s.key.name == data['sort'])
          .map((s) => s.key)
          .firstOrNull;
      String word(Object? v) => v is String ? v : '';
      return SortSetting(
        sort: sort ?? start.sort,
        desc: data['desc'] is bool ? data['desc'] as bool : start.desc,
        favourites: data['favourites'] == true,
        format: word(data['format']),
        genre: word(data['genre']),
        year: word(data['year']),
      );
    } catch (_) {
      return start;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SortSetting &&
      other.sort == sort &&
      other.desc == desc &&
      other.favourites == favourites &&
      other.format == format &&
      other.genre == genre &&
      other.year == year;

  @override
  int get hashCode => Object.hash(sort, desc, favourites, format, genre, year);
}

/// Where a screen's bar is kept between runs.
abstract class SortMemory {
  String? sortFor(String screen);
  void keepSort(String screen, String saved);
}

/// What the menus offer.
class SortOptions {
  const SortOptions(
      {this.formats = const [], this.genres = const [], this.years = const []});
  final List<String> formats;
  final List<String> genres;

  /// Newest first.
  final List<String> years;
}

/// A title as it sorts: no opening quote or "The", "A" or "An", any case.
String titleSortKey(String title) => title
    .replaceFirst(RegExp(r'''^['"]'''), '')
    .replaceFirst(RegExp(r'^(the|a|an)\s+', caseSensitive: false), '')
    .toLowerCase();

int _compareKeys(Object a, Object b) =>
    a is String ? a.compareTo(b as String) : (a as num).compareTo(b as num);

/// [items] in [setting]'s order. A key that isn't known goes last whichever
/// way it runs; ties go A to Z.
List<T> _ordered<T>(List<T> items, SortSetting setting,
    Object? Function(T) keyOf, String Function(T) nameOf) {
  final keys = {for (final item in items) item: keyOf(item)};
  int byName(T a, T b) =>
      titleSortKey(nameOf(a)).compareTo(titleSortKey(nameOf(b)));
  return [...items]..sort((a, b) {
      final ka = keys[a];
      final kb = keys[b];
      if (ka == null || kb == null) {
        if (ka == kb) return byName(a, b);
        return ka == null ? 1 : -1;
      }
      final order = _compareKeys(ka, kb);
      if (order != 0) return setting.desc ? -order : order;
      return byName(a, b);
    });
}

// --- the server's cards ---

/// The cards that pass [setting]'s filters, in its order.
List<Series> organiseSeries(List<Series> cards, SortSetting setting) {
  var out = cards;
  if (setting.favourites) out = out.where((c) => c.favorites).toList();
  if (setting.format.isNotEmpty) {
    out = out.where((c) => c.formats.contains(setting.format)).toList();
  }
  if (setting.genre.isNotEmpty) {
    out = out.where((c) => c.genres.contains(setting.genre)).toList();
  }
  if (setting.year.isNotEmpty) {
    out = out.where((c) => '${c.year}' == setting.year).toList();
  }
  return _ordered<Series>(
    out,
    setting,
    (c) => switch (setting.sort) {
      SortKey.newest => (c.latestYear ?? 0) * 100 + (c.latestMonth ?? 0),
      SortKey.recent => c.addedAt?.millisecondsSinceEpoch ?? 0,
      _ => titleSortKey(c.name),
    },
    (c) => c.name,
  );
}

/// What the server screens' menus offer: what the cards have.
SortOptions seriesSortOptions(List<Series> cards) {
  final years = <int>{for (final c in cards) ?c.year}.toList()
    ..sort((a, b) => b.compareTo(a));
  return SortOptions(
    formats: (<String>{for (final c in cards) ...c.formats}.toList()..sort()),
    genres: (<String>{for (final c in cards) ...c.genres}.toList()..sort()),
    years: [for (final y in years) '$y'],
  );
}

// --- the files on this tablet ---

// A to Z goes by the title the card shows, so the order reads right.
String _localName(LocalFile f) => f.title;

/// The files that pass [setting]'s filters, in its order. Favourites keeps
/// matched comics the server has as favourites.
List<LocalFile> organiseLocalFiles(List<LocalFile> files, SortSetting setting) {
  var out = files;
  if (setting.favourites) out = out.where((f) => f.favorite).toList();
  if (setting.format.isNotEmpty) {
    out = out.where((f) => f.comicInfo?.format == setting.format).toList();
  }
  if (setting.genre.isNotEmpty) {
    out = out
        .where((f) => f.comicInfo?.genres.contains(setting.genre) ?? false)
        .toList();
  }
  if (setting.year.isNotEmpty) {
    out = out.where((f) => '${f.comicInfo?.year}' == setting.year).toList();
  }
  return _ordered<LocalFile>(
    out,
    setting,
    (f) => switch (setting.sort) {
      SortKey.read => f.lastReadAt?.millisecondsSinceEpoch,
      SortKey.added => f.stamp,
      SortKey.year => f.comicInfo?.year,
      _ => titleSortKey(_localName(f)),
    },
    _localName,
  );
}

/// What Local files' menus offer: every value the files' ComicInfo has.
SortOptions localSortOptions(List<LocalFile> files) {
  final infos = [for (final f in files) ?f.comicInfo];
  final years = <int>{for (final i in infos) ?i.year}.toList()
    ..sort((a, b) => b.compareTo(a));
  return SortOptions(
    formats: (<String>{for (final i in infos) ?i.format}.toList()..sort()),
    genres: (<String>{for (final i in infos) ...i.genres}.toList()..sort()),
    years: [for (final y in years) '$y'],
  );
}
