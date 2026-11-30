// The saved links between server issues and matched files, one per issue and one
// per fingerprint (v2.8 Item 5).
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/matched_issue.dart';

class MatchedLinks {
  MatchedLinks(this._prefs);

  final SharedPreferences _prefs;

  static const _key = 'matched_issues';

  // What was last read from each store, so that screens can ask as they draw
  // without a thousand links being unpacked each time.
  static final _read =
      Expando<({List<String> saved, Map<int, MatchedIssue> links})>();

  Map<int, MatchedIssue> _load() {
    final saved = _prefs.getStringList(_key) ?? const <String>[];
    final last = _read[_prefs];
    if (last != null && listEquals(last.saved, saved)) return last.links;
    final links = [
      for (final raw in saved)
        MatchedIssue.fromJson(jsonDecode(raw) as Map<String, dynamic>),
    ];
    final byId = {for (final link in links) link.issueId: link};
    _read[_prefs] = (saved: saved, links: byId);
    return byId;
  }

  /// By issue id.
  Map<int, MatchedIssue> all() => Map.of(_load());

  MatchedIssue? find(int issueId) => _load()[issueId];

  MatchedIssue? forFingerprint(String fingerprint) =>
      _load().values.where((l) => l.fingerprint == fingerprint).firstOrNull;

  /// Adds the link, or replaces that of the same issue.
  void put(MatchedIssue link) => putAll([link]);

  /// [put] for many links, saved once.
  void putAll(Iterable<MatchedIssue> links) {
    if (links.isEmpty) return;
    _save(all()..addAll({for (final l in links) l.issueId: l}));
  }

  void remove(int issueId) {
    final links = all();
    if (links.remove(issueId) != null) _save(links);
  }

  void _save(Map<int, MatchedIssue> links) {
    _prefs.setStringList(
        _key, [for (final l in links.values) jsonEncode(l.toJson())]);
  }
}
