// What a copy on this device knows of the server issue it is: a download, or a
// matched file (v2.8 Item 5).
abstract interface class HeldIssue {
  int get issueId;
  String get series;
  String? get number;
  int? get volume;

  /// The issue that follows this one on the server. [nextChecked] is false until
  /// that is known; true with no id means nothing follows.
  int? get nextIssueId;
  String? get nextNumber;
  bool get nextChecked;

  /// This copy with what follows it: [id] null means nothing does, and
  /// [checked] false means it isn't known.
  HeldIssue withNext(int? id, String? number, {bool checked = true});
}
