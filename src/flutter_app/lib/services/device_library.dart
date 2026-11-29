// Saved places for comics that exist only on this device, kept in their own
// database by the fingerprint of their pages, along with what is listed about
// device files (file_catalogue.dart). Nothing here is ever synced.
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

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
        version: 2,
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
        },
        // Version 1 held only the comics, which are left as they are.
        onUpgrade: (db, _, _) => _createFileTables(db),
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
    if (rows.isEmpty) return null;
    final row = rows.single;
    return FileDetails(
      location: location,
      sizeBytes: row['size'] as int?,
      stamp: row['stamp'] as int?,
      pageCount: row['page_count'] as int?,
      fingerprint: row['fingerprint'] as String?,
      coverPath: row['cover_path'] as String?,
    );
  }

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
    if (rows.isEmpty) return null;
    final row = rows.single;
    final readAt = row['last_read_at'] as String?;
    return DeviceComic(
      fingerprint: fingerprint,
      name: row['name'] as String,
      location: row['location'] as String,
      pageCount: row['page_count'] as int,
      currentPage: row['current_page'] as int,
      status: row['status'] as String,
      lastReadAt: readAt == null ? null : DateTime.parse(readAt),
    );
  }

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
