import 'package:sqflite/sqflite.dart';
import '../cache_entry.dart';
import '../cache_storage.dart';

/// SQLite-backed [CacheStorage] for mobile and desktop platforms.
///
/// Uses a single `cache_entries` table with indexed `key` and `expires_at`
/// columns for fast lookups and TTL-based sweeps.
class SqliteCacheAdapter implements CacheStorage {
  final Database _db;

  SqliteCacheAdapter._(this._db);

  /// Opens (or creates) the cache database at [dbPath].
  // ignore: prefer_constructors_over_static_methods
  static Future<SqliteCacheAdapter> open({required String dbPath}) async {
    final db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: _createSchema,
    );
    return SqliteCacheAdapter._(db);
  }

  static Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cache_entries (
        key         TEXT PRIMARY KEY,
        data        TEXT NOT NULL,
        cached_at   TEXT NOT NULL,
        expires_at  TEXT NOT NULL,
        etag        TEXT,
        accessed_at TEXT NOT NULL DEFAULT (datetime('now'))
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_expires ON cache_entries(expires_at)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_accessed ON cache_entries(accessed_at)');
  }

  @override
  Future<CacheEntry?> read(String key) async {
    final rows = await _db.query(
      'cache_entries',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    // Update accessed_at for LRU tracking
    await _db.update(
      'cache_entries',
      {'accessed_at': DateTime.now().toUtc().toIso8601String()},
      where: 'key = ?',
      whereArgs: [key],
    );

    return CacheEntry.fromMap(rows.first);
  }

  @override
  Future<void> write(CacheEntry entry) async {
    final map = entry.toMap()
      ..['accessed_at'] = DateTime.now().toUtc().toIso8601String();
    await _db.insert(
      'cache_entries',
      map,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> delete(String key) async {
    await _db.delete('cache_entries', where: 'key = ?', whereArgs: [key]);
  }

  @override
  Future<List<String>> keysForTable(String table) async {
    final rows = await _db.query(
      'cache_entries',
      columns: ['key'],
      where: 'key LIKE ?',
      whereArgs: ['$table:%'],
    );
    return rows.map((r) => r['key'] as String).toList();
  }

  @override
  Future<int> count() async {
    final result =
        await _db.rawQuery('SELECT COUNT(*) as c FROM cache_entries');
    return (result.first['c'] as int?) ?? 0;
  }

  @override
  Future<void> clearAll() async {
    await _db.delete('cache_entries');
  }

  /// Removes all entries that have passed their `expires_at` timestamp.
  /// Call periodically to keep storage lean.
  Future<int> sweepExpired() async {
    return _db.delete(
      'cache_entries',
      where: 'expires_at < ?',
      whereArgs: [DateTime.now().toUtc().toIso8601String()],
    );
  }

  /// Returns the [n] least-recently-accessed keys (for LRU eviction).
  Future<List<String>> lruKeys(int n) async {
    final rows = await _db.query(
      'cache_entries',
      columns: ['key'],
      orderBy: 'accessed_at ASC',
      limit: n,
    );
    return rows.map((r) => r['key'] as String).toList();
  }

  @override
  Future<void> dispose() async {
    await _db.close();
  }
}
