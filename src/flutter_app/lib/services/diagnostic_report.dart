import 'error_log.dart';

/// What the report counts on this device.
class ReportCounts {
  const ReportCounts({
    this.watchedFolders = 0,
    this.comicsOnDevice = 0,
    this.openedOnTheirOwn = 0,
    this.matchedToServer = 0,
    this.downloads = 0,
    this.waitingToSync = 0,
  });

  final int watchedFolders;
  final int comicsOnDevice;
  final int openedOnTheirOwn;
  final int matchedToServer;
  final int downloads;
  final int waitingToSync;
}

/// The diagnostic report (v2.14 Item 10): plain text the person reads, then
/// pastes into a message about a problem. It says what is running and how it is
/// set up (counts and non-secret settings, never the server's address or a
/// folder list) and ends with the last lines of the log. The app never sends it
/// anywhere.
String buildDiagnosticReport({
  required String version,
  required String system,
  required String dart,
  required String screen,
  required String theme,
  required String readingMode,
  required int titlesPerPage,
  required bool serverSet,
  bool offline = false,
  required bool serverReachable,
  required String? serverVersion,
  required ReportCounts counts,
  required List<String> logLines,
  required DateTime now,
  List<String> hidden = const [],
}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final utc = now.toUtc();
  final made = '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}';
  final lines = <String>[
    'digib00age tablet app diagnostic report',
    'Made: $made UTC',
    '',
    '== App ==',
    'Version: $version',
    'System: $system',
    'Screen: $screen',
    'Dart: $dart',
    '',
    '== Settings ==',
    'Theme: $theme',
    'Reading mode: $readingMode',
    'Titles per page: $titlesPerPage',
    '',
    '== Server ==',
    'Server set: ${serverSet ? 'yes' : 'no'}',
    if (serverSet) ...[
      'Gone offline: ${offline ? 'yes' : 'no'}',
      'Answered just now: ${serverReachable ? 'yes' : 'no'}',
      'Server version: ${serverVersion ?? 'unknown'}',
    ],
    '',
    '== Comics on this device ==',
    'Watched folders: ${counts.watchedFolders}',
    'Comics in watched folders: ${counts.comicsOnDevice} '
        '(${counts.openedOnTheirOwn} more opened on their own)',
    'Matched to the server: ${counts.matchedToServer}',
    'Downloaded for offline: ${counts.downloads}',
    'Places waiting to be sent: ${counts.waitingToSync}',
    '',
    '== Last ${ErrorLog.reportLines} lines of the log ==',
    ...(logLines.isEmpty ? ['(the log is empty)'] : logLines),
    '',
    "Not included: the server's address, the list of watched folders, comic "
        'contents or pictures.',
    'File names can appear in the log lines above, because they identify a fault.',
  ];
  return '${ErrorLog.scrub(lines.join('\n'), hidden)}\n';
}
