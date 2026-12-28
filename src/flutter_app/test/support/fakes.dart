// Shared test helpers. Only the network calls and the platform channels are
// faked — storage, archive decoding and the services themselves are real.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_mover.dart';
import 'package:digib00age/services/fd_source.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/match_store.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeApi extends ApiService {
  FakeApi() : super('http://test.invalid');

  List<int> downloadBytes = cbzBytes();
  String downloadExtension = '.cbz';
  final downloadCalls = <int>[];

  final syncPayloads = <Map<String, dynamic>>[];
  Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)? onSync;

  @override
  Future<(Stream<List<int>> bytes, String extension)> downloadIssue(int issueId) async {
    downloadCalls.add(issueId);
    return (Stream.value(downloadBytes), downloadExtension);
  }

  @override
  Future<Map<String, dynamic>> syncProgress(Map<String, dynamic> payload) async {
    syncPayloads.add(payload);
    return onSync!(payload);
  }

  final progressCalls = <(int, int?, String?)>[];
  Future<void> Function()? onUpdateProgress;

  @override
  Future<void> updateProgress(int issueId, {String? status, int? currentPage}) async {
    progressCalls.add((issueId, currentPage, status));
    await onUpdateProgress?.call();
  }

  final issueCalls = <int>[];
  Future<Issue> Function(int id)? onGetIssue;

  @override
  Future<Issue> getIssue(int id) async {
    issueCalls.add(id);
    if (onGetIssue == null) throw ApiException(500, '');
    return onGetIssue!(id);
  }

  final matchCalls =
      <({List<String> fingerprints, List<int> issueIds})>[];
  Future<MatchReply> Function(List<String> fingerprints, List<int> issueIds)?
      onMatch;

  /// A server without the endpoint, unless [onMatch] is set.
  @override
  Future<MatchReply> match({
    List<String> fingerprints = const [],
    List<int> issueIds = const [],
  }) async {
    matchCalls.add((fingerprints: fingerprints, issueIds: issueIds));
    if (onMatch == null) throw ApiException(404, 'Not Found');
    return onMatch!(fingerprints, issueIds);
  }

  final markCalls = <(int, bool)>[];
  bool markSucceeds = true;

  @override
  Future<bool> markRead(int issueId) async {
    markCalls.add((issueId, true));
    return markSucceeds;
  }

  @override
  Future<bool> markUnread(int issueId) async {
    markCalls.add((issueId, false));
    return markSucceeds;
  }
}

/// A move held until the test ends it; the real one is covered in
/// download_mover_test.dart.
class FakeMover extends Fake implements DownloadMover {
  @override
  bool supported = true;
  /// False for a move given up before a folder is chosen.
  bool choosesFolder = true;
  final calls = <int>[];
  /// What the move does to the device when it succeeds.
  Future<void> Function(int issueId)? onMoved;
  // Made inside move(), so that it belongs to the test's fake-async zone.
  late Completer<MoveResult> _end;

  void finish(MoveResult result) => _end.complete(result);

  @override
  Future<MoveResult> move(int issueId,
      {required void Function() onCopying}) async {
    calls.add(issueId);
    _end = Completer<MoveResult>();
    if (choosesFolder) onCopying();
    final result = await _end.future;
    if (result.outcome == MoveOutcome.moved) await onMoved?.call(issueId);
    return result;
  }
}

/// The server's saved answers held in memory; the database is covered in
/// file_catalogue_test.dart.
class MemoryMatchStore implements MatchStore {
  final files = <String, FileAnswer>{};
  final issues = <int, ServerDetails>{};
  bool failsToRead = false;
  bool failsToSave = false;
  /// How often one answer or issue, and everything, were asked for.
  var singleReads = 0;
  var allReads = 0;

  @override
  Future<Map<String, FileAnswer>> fileAnswers() async {
    allReads++;
    if (failsToRead) throw Exception('unreadable');
    return Map.of(files);
  }

  @override
  Future<FileAnswer?> fileAnswer(String fingerprint) async {
    singleReads++;
    if (failsToRead) throw Exception('unreadable');
    return files[fingerprint];
  }

  @override
  Future<Map<int, ServerDetails>> serverIssues() async {
    allReads++;
    if (failsToRead) throw Exception('unreadable');
    return Map.of(issues);
  }

  @override
  Future<ServerDetails?> serverIssue(int issueId) async {
    singleReads++;
    if (failsToRead) throw Exception('unreadable');
    return issues[issueId];
  }

  @override
  Future<void> saveAnswers({
    Map<String, FileAnswer> files = const {},
    Iterable<String> unanswered = const [],
    List<ServerDetails> issues = const [],
  }) async {
    if (failsToSave) throw Exception('full');
    unanswered.forEach(this.files.remove);
    this.files.addAll(files);
    this.issues.addAll({for (final i in issues) i.issueId: i});
  }

  @override
  Future<void> forgetAnswers() async {
    files.clear();
    issues.clear();
  }
}

/// Saved places held in memory; the database is covered in
/// device_library_test.dart.
class MemoryDeviceLibrary implements DeviceLibrary {
  final comics = <String, DeviceComic>{};
  bool failsToFind = false;
  bool failsToSave = false;

  @override
  Future<DeviceComic?> find(String fingerprint) async {
    finds++;
    if (failsToFind) throw Exception('unreadable');
    return comics[fingerprint];
  }

  /// How often one comic, and all of them, were asked for.
  var finds = 0;
  var allReads = 0;

  @override
  Future<Map<String, DeviceComic>> all() async {
    allReads++;
    if (failsToFind) throw Exception('unreadable');
    return Map.of(comics);
  }

  @override
  Future<void> save(DeviceComic comic) async {
    if (failsToSave) throw Exception('full');
    comics[comic.fingerprint] = comic;
  }
}

/// Listed files held in memory; the database is covered in
/// file_catalogue_test.dart.
class MemoryFileCatalogue implements FileCatalogue {
  /// Newest first.
  final listed = <OpenedFile>[];
  final known = <String, FileDetails>{};
  bool failsToAdd = false;
  bool failsToList = false;
  bool failsToListFolders = false;
  /// Oldest first.
  final added = <AddedFolder>[];
  /// Each folder's last listing.
  final listings = <String, List<FoundFile>>{};
  /// How often one file's details, and everyone's, were asked for.
  var detailsReads = 0;
  var allDetailsReads = 0;

  @override
  Future<List<OpenedFile>> opened() async {
    if (failsToList) throw Exception('unreadable');
    return List.of(listed);
  }

  @override
  Future<List<OpenedFile>> addOpened(OpenedFile file,
      {String? replaces}) async {
    if (failsToAdd) throw Exception('full');
    final dropped = [
      for (final f in listed)
        if (f.location == replaces && f.location != file.location) f,
    ];
    listed.removeWhere(
        (f) => f.location == replaces || f.location == file.location);
    listed.insert(0, file);
    if (listed.length > openedFileLimit) {
      dropped.addAll(listed.sublist(openedFileLimit));
      listed.removeRange(openedFileLimit, listed.length);
    }
    return dropped;
  }

  @override
  Future<void> removeOpened(String location) async {
    listed.removeWhere((f) => f.location == location);
    known.remove(location);
  }

  @override
  Future<FileDetails?> details(String location) async {
    detailsReads++;
    return known[location];
  }

  @override
  Future<void> saveDetails(FileDetails details) async =>
      known[details.location] = details;

  @override
  Future<Map<String, FileDetails>> allDetails() async {
    allDetailsReads++;
    return Map.of(known);
  }

  @override
  Future<List<AddedFolder>> folders() async {
    if (failsToListFolders) throw Exception('unreadable');
    return List.of(added);
  }

  @override
  Future<void> addFolder(AddedFolder folder) async {
    if (!added.any((f) => f.tree == folder.tree)) added.add(folder);
  }

  @override
  Future<void> removeFolder(String tree) async {
    for (final f in listings.remove(tree) ?? const <FoundFile>[]) {
      known.remove(f.location);
    }
    added.removeWhere((f) => f.tree == tree);
  }

  @override
  Future<List<FoundFile>> folderFiles(String tree) async =>
      List.of(listings[tree] ?? const []);

  @override
  Future<({String tree, FoundFile file})?> folderFile(String location) async {
    for (final MapEntry(key: tree, value: files) in listings.entries) {
      for (final f in files) {
        if (f.location == location) return (tree: tree, file: f);
      }
    }
    return null;
  }

  @override
  Future<void> replaceFolderFiles(String tree, List<FoundFile> files) async {
    if (added.any((f) => f.tree == tree)) listings[tree] = List.of(files);
  }
}

/// The server's issue, matching [manifestEntry] unless told otherwise.
Issue serverIssue(
  int id, {
  String series = 'The Foundry',
  String? number = '1',
  String? title,
  int? volume,
  int? pageCount = 3,
  int currentPage = 0,
  String readStatus = 'unread',
  int? nextIssueId,
}) =>
    Issue.fromJson({
      'id': id,
      'series': series,
      'number': number,
      'title': title,
      'volume': volume,
      'page_count': pageCount,
      'current_page': currentPage,
      'read_status': readStatus,
      'next_issue_id': nextIssueId,
    });

/// A saved download manifest entry.
String manifestEntry(int id, {String series = 'The Foundry', String? number = '1'}) =>
    jsonEncode({
      'issueId': id,
      'series': series,
      'number': number,
      'title': null,
      'localFilePath': '/nowhere/$id.cbz',
      'pageCount': 3,
      'downloadedAt': DateTime.utc(2026).toIso8601String(),
    });

/// Descriptors over files held in memory.
class FakeDescriptors implements Descriptors {
  final _files = <int, List<int>>{};
  var _next = 100;

  /// The most one read gives back.
  int? atMost;

  /// Reads find nothing from here on, as if the file had been cut short.
  int? endsAt;
  var seekable = true;
  var fails = false;
  var reads = 0;
  final closed = <int>[];

  /// Those handed out and not yet closed.
  Set<int> get open => _files.keys.toSet().difference(closed.toSet());

  int add(List<int> bytes) {
    final fd = _next++;
    _files[fd] = bytes;
    return fd;
  }

  @override
  int length(int fd) => seekable ? _files[fd]!.length : -1;

  @override
  Uint8List read(int fd, int start, int count) {
    expect(closed, isNot(contains(fd)), reason: 'read after close');
    reads++;
    if (fails) throw const FileSystemException('read failed');
    final bytes = _files[fd]!;
    int end = math.min(start + math.min(count, atMost ?? count), bytes.length);
    if (endsAt != null) end = math.min(end, endsAt!);
    return Uint8List.fromList(bytes.sublist(start, math.max(start, end)));
  }

  @override
  void close(int fd) => closed.add(fd);
}

/// The Android side of the file channel: links, their bytes, and what the app
/// asked for.
class FakeDeviceChannel {
  FakeDeviceChannel(this.io) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, _handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  /// The folders the app can read, as Android would list them.
  final held = <String>{};

  static const _channel = MethodChannel('digib00age/local_file_picker');

  final FakeDescriptors io;

  /// What each link holds. Opening one that isn't here fails.
  final files = <String, List<int>>{};
  final calls = <(String, Object?)>[];

  /// What the picker answers.
  Map<String, Object?>? picks;
  String? copiesTo = '/cache/comic.cbz';

  /// What is said of a file sent with "Open With".
  Map<String, Object?>? shares;

  /// Holds up opening until completed.
  Completer<void>? hold;

  /// What the folder picker answers.
  Map<String, Object?>? picksFolder;
  /// What each added folder holds. Listing one that isn't here fails.
  final folders = <String, List<Map<String, Object?>>>{};
  /// Holds up listing until completed.
  Completer<void>? holdListing;
  bool failsToRelease = false;
  /// The folders of moves an earlier run didn't finish.
  List<String> interrupted = const [];

  /// What each folder being written into already holds, by its link.
  final names = <String, List<String>>{};
  /// Files the app has written into folders and may still rename or delete, by
  /// link: the added folder each was written through.
  final made = <String, String>{};
  bool failsToCopy = false;
  bool failsToRename = false;
  /// What a copy ends up holding, if not what was copied.
  List<int>? copiesAs;
  /// Runs once a copy has been written.
  FutureOr<void> Function()? onCopied;
  var _copies = 0;

  List<Object?> argumentsOf(String method) =>
      [for (final (name, argument) in calls) if (name == method) argument];

  Future<Object?> _handle(MethodCall call) async {
    calls.add((call.method, call.arguments));
    switch (call.method) {
      case 'pickCbz':
        return picks;
      case 'resolveSharedUri':
        return shares;
      case 'openForReading':
        await hold?.future;
        final bytes = files[call.arguments];
        if (bytes == null) throw PlatformException(code: 'OPEN_FAILED');
        return io.add(bytes);
      case 'copyToApp':
        if (copiesTo == null) throw PlatformException(code: 'COPY_FAILED');
        return copiesTo;
      case 'releaseAccess':
      case 'deleteCopy':
        return null;
      case 'pickFolder':
        final uri = picksFolder?['uri'];
        if (uri is String) held.add(uri);
        return picksFolder;
      case 'heldFolders':
        return held.toList();
      case 'listFolder':
        await holdListing?.future;
        final found = folders[call.arguments];
        if (found == null) throw PlatformException(code: 'LIST_FAILED');
        return found;
      case 'releaseFolder':
        if (failsToRelease) throw PlatformException(code: 'RELEASE_FAILED');
        held.remove(call.arguments);
        return null;
      case 'dropFolderWrite':
        return null;
      case 'interruptedMoves':
        final folders = interrupted;
        interrupted = const [];
        return folders;
      case 'copyIntoFolder':
        if (failsToCopy) throw PlatformException(code: 'COPY_FAILED');
        final wanted = call.arguments as Map;
        final source = wanted['source'] as String;
        final link = '${wanted['tree']}/part${++_copies}';
        files[link] =
            copiesAs ?? files[source] ?? File(source).readAsBytesSync();
        made[link] = wanted['tree'] as String;
        await onCopied?.call();
        return link;
      case 'namesInFolder':
        return names[(call.arguments as Map)['folder']] ?? const <String>[];
      case 'renameMade':
        final wanted = call.arguments as Map;
        final link = wanted['uri'] as String;
        final tree = made[link];
        if (failsToRename || tree == null) {
          throw PlatformException(code: 'RENAME_FAILED');
        }
        final name = wanted['name'] as String;
        final renamed = '$tree/$name';
        final bytes = files[renamed] = files.remove(link)!;
        made
          ..remove(link)
          ..[renamed] = tree;
        folders[tree]
            ?.add(foundEntry(renamed, name, size: bytes.length, modified: 7));
        return renamed;
      case 'deleteMade':
        final tree = made.remove(call.arguments);
        if (tree == null) throw PlatformException(code: 'DELETE_FAILED');
        files.remove(call.arguments);
        folders[tree]?.removeWhere((f) => f['uri'] == call.arguments);
        return null;
      default:
        throw MissingPluginException(call.method);
    }
  }
}

/// One comic in a folder listing.
Map<String, Object?> foundEntry(String location, String name,
        {String path = '', int size = 100, int modified = 1}) =>
    {
      'uri': location,
      'name': name,
      'path': path,
      'size': size,
      'modified': modified,
    };

/// A real (tiny) CBZ with [pages] image entries.
List<int> cbzBytes({int pages = 3}) {
  final archive = Archive();
  for (var i = 1; i <= pages; i++) {
    final data = utf8.encode('page $i');
    archive.addFile(ArchiveFile('p$i.jpg', data.length, data));
  }
  return ZipEncoder().encode(archive)!;
}

Future<SettingsService> loadSettings([Map<String, Object> values = const {}]) {
  SharedPreferences.setMockInitialValues(values);
  return SettingsService.load();
}

/// Points the app-documents directory at a fresh temp folder, removed after the
/// test. Fails the test before anything is written if the redirect didn't take.
Future<Directory> useTempDocumentsDir() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('digib00age_test_');
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final resolved = await getApplicationDocumentsDirectory();
  expect(resolved.path, dir.path,
      reason: 'path_provider was not redirected; refusing to write files');
  return dir;
}
