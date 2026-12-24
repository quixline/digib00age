// The server's issue pages for comics on this device, as it last sent them
// (v2.18 Item 6): a download's, kept when it is downloaded, and any page of a
// comic on this device that has been opened since. Shown when the server can't
// be reached, or the app has gone offline. Forgotten with the server's other
// answers when the server changes.

/// One kept page: the issue as the server sent it, and when.
typedef KeptIssuePage = ({Map<String, dynamic> json, DateTime savedAt});

abstract class IssuePageStore {
  Future<void> keepIssuePage(int issueId, Map<String, dynamic> json);

  Future<KeptIssuePage?> keptIssuePage(int issueId);

  Future<void> forgetIssuePage(int issueId);
}

/// Kept while the app runs, for tests.
class MemoryIssuePages implements IssuePageStore {
  final kept = <int, KeptIssuePage>{};

  @override
  Future<void> keepIssuePage(int issueId, Map<String, dynamic> json) async =>
      kept[issueId] = (json: json, savedAt: DateTime.now());

  @override
  Future<KeptIssuePage?> keptIssuePage(int issueId) async => kept[issueId];

  @override
  Future<void> forgetIssuePage(int issueId) async => kept.remove(issueId);
}
