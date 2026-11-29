// Saved places for comics that exist only on this device, kept in their own
// database by the fingerprint of their pages, along with what is listed about
// device files (file_catalogue.dart). Nothing here is ever synced.
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'device_folders.dart';
import 'file_catalogue.dart';
import 'settings_service.dart';

class DeviceComic {
  /// What identifies the comic; see LocalCbzService.fingerprint.
  final String fingerprint;
  // As last seen. Only labels: the comic may be renamed or moved.
  final String name;
  final String location;
  final int pageCount;
  final int currentPage;
  /// "unread", "reading" or "read".
  final String status;
  /// When a page was last turned; opening is not reading.
  final DateTime? lastReadAt;

  const DeviceComic({
    required this.fingerprint,
    required this.name,
    required this.location,
    required this.pageCount,
    required this.currentPage,
    required this.status,
    this.lastReadAt,
  });

  DeviceComic copyWith({
    String? name,
    String? location,
    int? currentPage,
    String? status,
    DateTime? lastReadAt,
  }) =>
      DeviceComic(
        fingerprint: fingerprint,
        name: name ?? this.name,
        location: location ?? this.location,
        pageCount: pageCount,
        currentPage: currentPage ?? this.currentPage,
        status: status ?? this.status,
        lastReadAt: lastReadAt ?? this.lastReadAt,
      );

  /// This comic after its reader moved to [page].
  DeviceComic turnedTo(int page, DateTime at) => copyWith(
        currentPage: page,
        status: page == pageCount - 1 ? 'read' : 'reading',
        lastReadAt: at,
      );
}

abstract class DeviceLibrary {
  Future<DeviceComic?> find(String fingerprint);

  /// Every saved comic, by fingerprint.
  Future<Map<String, DeviceComic>> all();

  /// Adds the comic, or replaces the record with the same fingerprint.
  Future<void> save(DeviceComic comic);
}

class SqliteDeviceLibrary implements DeviceLibrary, FileCatalogue {
  /// The app uses the defaults; tests pass a desktop factory and a path.
  SqliteDeviceLibrary({this._factory, this._path});

  final DatabaseFactory? _factory;
  final String? _path;
  Future<Database>? _database;

  static const _table = 'comics';
  static const _openedTable = 'opened_files';
  static const _detailsTable = 'file_details';
  static const _foldersTable = 'folders';
  static const _folderFilesTable = 'folder_files';

  // Opened on first use. A failure isn't remembered, so a later call tries
  // again.
  Future<Database> _open() => _database ??= _create().onError((e, stack) {
        _database = null;
        return Future<Database>.error(e!, stack);
      });

  Future<Database> _create() async {
    final factory = _factory ?? databaseFactory;
    final path = _path ??
        p.join(await factory.getDatabasesPath(), 'device_library.db');
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE $_table (
              fingerprint TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              location TEXT NOT NULL,
              page_count INTEGER NOT NULL,
              current_page INTEGER NOT NULL,
              status TEXT NOT NULL,
              last_read_at TEXT
            )''');
          await _createFileTables(db);
          await _createFolderTables(db);
        },
        // Version 1 held only the comics, version 2 added the file tables.
        // What is there is left as it is.
        onUpgrade: (db, from, _) async {
          if (from < 2) await _createFileTables(db);
          if (from < 3) await _createFolderTables(db);
        },
      ),
    );
  }

  static Future<void> _createFileTables(Database db) async {
    await db.execute('''
      CREATE TABLE $_openedTable (
        location TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        provider TEXT,
        added_at INTEGER NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE $_detailsTable (
        location TEXT PRIMARY KEY,
        size INTEGER,
        stamp INTEGER,
        page_count INTEGER,
        fingerprint TEXT,
        cover_path TEXT
      )''');
  }

  static Future<void> _createFolderTables(Database db) async {
    await db.execute('''
      CREATE TABLE $_foldersTable (
        tree TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        added_at INTEGER NOT NULL
      )''');
    // A file's link names the folder it was listed through, so it is in one.
    await db.execute('''
      CREATE TABLE $_folderFilesTable (
        location TEXT PRIMARY KEY,
        tree TEXT NOT NULL,
        name TEXT NOT NULL,
        path TEXT NOT NULL,
        size INTEGER NOT NULL,
        modified INTEGER NOT NULL
      )''');
    await db.execute(
        'CREATE INDEX folder_files_tree ON $_folderFilesTable (tree)');
  }

  @override
  Future<List<OpenedFile>> opened() async =>
      _openedRows(await _open());

  static Future<List<OpenedFile>> _openedRows(DatabaseExecutor db) async => [
        for (final row in await db.query(_openedTable,
            orderBy: 'added_at DESC, rowid DESC'))
          OpenedFile(
            location: row['location'] as String,
            name: row['name'] as String,
            provider: row['provider'] as String?,
            addedAt: DateTime.fromMicrosecondsSinceEpoch(
                row['added_at'] as int,
                isUtc: true),
          ),
      ];

  @override
  Future<List<OpenedFile>> addOpened(OpenedFile file,
      {String? replaces}) async {
    return (await _open()).transaction((db) async {
      final dropped = [
        for (final f in await _openedRows(db))
          if (f.location == replaces && f.location != file.location) f,
      ];
      for (final f in dropped) {
        await _forget(db, f.location);
      }
      await db.insert(
        _openedTable,
        {
          'location': file.location,
          'name': file.name,
          'provider': file.provider,
          'added_at': file.addedAt.microsecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final listed = await _openedRows(db);
      for (final f in listed.skip(openedFileLimit)) {
        await _forget(db, f.location);
        dropped.add(f);
      }
      return dropped;
    });
  }

  static Future<void> _forget(DatabaseExecutor db, String location) async {
    for (final table in [_openedTable, _detailsTable]) {
      await db.delete(table, where: 'location = ?', whereArgs: [location]);
    }
  }

  @override
  Future<void> removeOpened(String location) async =>
      (await _open()).transaction((db) => _forget(db, location));

  @override
  Future<FileDetails?> details(String location) async {
    final rows = await (await _open())
        .query(_detailsTable, where: 'location = ?', whereArgs: [location]);
    return rows.isEmpty ? null : _detailsFrom(rows.single);
  }

  static FileDetails _detailsFrom(Map<String, Object?> row) => FileDetails(
        location: row['location'] as String,
        sizeBytes: row['size'] as int?,
        stamp: row['stamp'] as int?,
        pageCount: row['page_count'] as int?,
        fingerprint: row['fingerprint'] as String?,
        coverPath: row['cover_path'] as String?,
      );

  @override
  Future<Map<String, FileDetails>> allDetails() async => {
        for (final row in await (await _open()).query(_detailsTable))
          row['location'] as String: _detailsFrom(row),
      };

  @override
  Future<List<AddedFolder>> folders() async => [
        for (final row in await (await _open())
            .query(_foldersTable, orderBy: 'added_at, rowid'))
          AddedFolder(
            tree: row['tree'] as String,
            name: row['name'] as String,
            addedAt: DateTime.fromMicrosecondsSinceEpoch(
                row['added_at'] as int,
                isUtc: true),
          ),
      ];

  @override
  Future<void> addFolder(AddedFolder folder) async {
    await (await _open()).insert(
      _foldersTable,
      {
        'tree': folder.tree,
        'name': folder.name,
        'added_at': folder.addedAt.microsecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  @override
  Future<void> removeFolder(String tree) async =>
      (await _open()).transaction((db) async {
        await db.delete(_detailsTable,
            where: 'location IN '
                '(SELECT location FROM $_folderFilesTable WHERE tree = ?)',
            whereArgs: [tree]);
        for (final table in [_folderFilesTable, _foldersTable]) {
          await db.delete(table, where: 'tree = ?', whereArgs: [tree]);
        }
      });

  static FoundFile _foundFrom(Map<String, Object?> row) => FoundFile(
        location: row['location'] as String,
        name: row['name'] as String,
        path: row['path'] as String,
        size: row['size'] as int,
        modified: row['modified'] as int,
      );

  @override
  Future<List<FoundFile>> folderFiles(String tree) async => [
        for (final row in await (await _open())
            .query(_folderFilesTable, where: 'tree = ?', whereArgs: [tree]))
          _foundFrom(row),
      ];

  @override
  Future<({String tree, FoundFile file})?> folderFile(String location) async {
    final rows = await (await _open()).query(_folderFilesTable,
        where: 'location = ?', whereArgs: [location]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (tree: row['tree'] as String, file: _foundFrom(row));
  }

  @override
  Future<void> replaceFolderFiles(String tree, List<FoundFile> files) async =>
      (await _open()).transaction((db) async {
        final added = await db
            .query(_foldersTable, where: 'tree = ?', whereArgs: [tree]);
        if (added.isEmpty) return;
        final batch = db.batch()
          ..delete(_folderFilesTable, where: 'tree = ?', whereArgs: [tree]);
        for (final f in files) {
          batch.insert(
            _folderFilesTable,
            {
              'location': f.location,
              'tree': tree,
              'name': f.name,
              'path': f.path,
              'size': f.size,
              'modified': f.modified,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });

  @override
  Future<void> saveDetails(FileDetails details) async {
    await (await _open()).insert(
      _detailsTable,
      {
        'location': details.location,
        'size': details.sizeBytes,
        'stamp': details.stamp,
        'page_count': details.pageCount,
        'fingerprint': details.fingerprint,
        'cover_path': details.coverPath,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<DeviceComic?> find(String fingerprint) async {
    final rows = await (await _open()).query(_table,
        where: 'fingerprint = ?', whereArgs: [fingerprint]);
    return rows.isEmpty ? null : _comicFrom(rows.single);
  }

  static DeviceComic _comicFrom(Map<String, Object?> row) {
    final readAt = row['last_read_at'] as String?;
    return DeviceComic(
      fingerprint: row['fingerprint'] as String,
      name: row['name'] as String,
      location: row['location'] as String,
      pageCount: row['page_count'] as int,
      currentPage: row['current_page'] as int,
      status: row['status'] as String,
      lastReadAt: readAt == null ? null : DateTime.parse(readAt),
    );
  }

  @override
  Future<Map<String, DeviceComic>> all() async => {
        for (final row in await (await _open()).query(_table))
          row['fingerprint'] as String: _comicFrom(row),
      };

  @override
  Future<void> save(DeviceComic comic) async {
    await (await _open()).insert(
      _table,
      {
        'fingerprint': comic.fingerprint,
        'name': comic.name,
        'location': comic.location,
        'page_count': comic.pageCount,
        'current_page': comic.currentPage,
        'status': comic.status,
        'last_read_at': comic.lastReadAt?.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> close() async {
    final database = _database;
    _database = null;
    await (await database)?.close();
  }
}

/// The record for a comic being opened, saved with its current name and
/// location. A comic not seen before takes the place saved the old way, by
/// location or by [oldLocation] (where its cache copy was), if that was for the
/// same number of pages.
Future<DeviceComic> openDeviceComic(
  DeviceLibrary library,
  SettingsService settings, {
  required String fingerprint,
  required String name,
  required String location,
  required int pageCount,
  String? oldLocation,
}) async {
  final known = await library.find(fingerprint);
  var comic = known?.copyWith(name: name, location: location);
  String? carried;
  if (comic == null) {
    var page = 0;
    for (final key in [location, ?oldLocation]) {
      final old = settings.getLocalProgress(key);
      if (old == null || old.totalPages != pageCount) continue;
      page = old.currentPage.clamp(0, math.max<int>(pageCount - 1, 0));
      carried = key;
      break;
    }
    comic = DeviceComic(
      fingerprint: fingerprint,
      name: name,
      location: location,
      pageCount: pageCount,
      currentPage: page,
      status: page == 0
          ? 'unread'
          : page == pageCount - 1
              ? 'read'
              : 'reading',
    );
  }
  // A one-page comic has no page to turn: opening it is reading it.
  if (pageCount == 1) comic = comic.copyWith(status: 'read');
  await library.save(comic);
  // Only once the place is safely saved.
  if (carried != null) settings.removeLocalProgress(carried);
  return comic;
}
