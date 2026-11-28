// Saved places for comics that exist only on this device, kept in their own
// database by the fingerprint of their pages. Nothing here is ever synced.
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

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

class SqliteDeviceLibrary implements DeviceLibrary {
  /// The app uses the defaults; tests pass a desktop factory and a path.
  SqliteDeviceLibrary({this._factory, this._path});

  final DatabaseFactory? _factory;
  final String? _path;
  Future<Database>? _database;

  static const _table = 'comics';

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
        version: 1,
        onCreate: (db, _) => db.execute('''
          CREATE TABLE $_table (
            fingerprint TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            location TEXT NOT NULL,
            page_count INTEGER NOT NULL,
            current_page INTEGER NOT NULL,
            status TEXT NOT NULL,
            last_read_at TEXT
          )'''),
      ),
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
