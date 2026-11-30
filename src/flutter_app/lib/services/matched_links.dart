// The saved links between server issues and matched files, one per issue and one
// per fingerprint (v2.8 Item 5).
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/matched_issue.dart';

class MatchedLinks {
  MatchedLinks(this._prefs);

  final SharedPreferences _prefs;

  static const _key = 'matched_issues';

  /// By issue id.
  Map<int, MatchedIssue> all() {
    final links = [
      for (final raw in _prefs.getStringList(_key) ?? const <String>[])
        MatchedIssue.fromJson(jsonDecode(raw) as Map<String, dynamic>),
    ];
    return {for (final link in links) link.issueId: link};
  }

  MatchedIssue? find(int issueId) => all()[issueId];

  MatchedIssue? forFingerprint(String fingerprint) =>
      all().values.where((l) => l.fingerprint == fingerprint).firstOrNull;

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
