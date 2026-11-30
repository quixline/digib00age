// The server's last answers about files and issues, kept so that they show while
// it can't be reached (v2.8 Item 4).
import '../models/server_details.dart';

/// The server's answer about a file, by its fingerprint.
class FileAnswer {
  const FileAnswer(this.issueId);

  /// Null: the server has no such comic.
  final int? issueId;
}

abstract class MatchStore {
  /// By fingerprint. A file not in it has had no answer.
  Future<Map<String, FileAnswer>> fileAnswers();

  /// Null if there has been no answer.
  Future<FileAnswer?> fileAnswer(String fingerprint);

  /// By issue id.
  Future<Map<int, ServerDetails>> serverIssues();

  Future<ServerDetails?> serverIssue(int issueId);

  /// Saves one reply, all or nothing. The [unanswered] fingerprints lose any
  /// answer they had.
  Future<void> saveAnswers({
    Map<String, FileAnswer> files = const {},
    Iterable<String> unanswered = const [],
    List<ServerDetails> issues = const [],
  });

  Future<void> forgetAnswers();
}
