import 'dart:convert';
import 'package:sqflite/sqflite.dart';

/// Tracks the last-sync checkpoint for each table.
///
/// Stored as a single `sync_manifest` table in the queue SQLite database.
/// Used by [DeltaSync] to build `updated_at > ?` filters that fetch only
/// rows changed since the last sync — avoiding full-table downloads.
class SyncManifest {
  final Database? _db;

  /// In-memory fallback when no database is available (web / tests).
  final Map<String, DateTime> _memoryStore = {};

  SyncManifest({required Database? db}) : _db = db;

  // ─────────────────── Schema ───────────────────────────────────────────────

  static Future<void> createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_manifest (
        table_name   TEXT PRIMARY KEY,
        last_sync_at TEXT NOT NULL,
        row_count    INTEGER NOT NULL DEFAULT 0,
        checksum     TEXT
      )
    ''');
  }

  // ─────────────────── Read ─────────────────────────────────────────────────

  /// Returns the last sync timestamp for [table], or `null` if never synced.
  Future<DateTime?> lastSyncAt(String table) async {
    if (_db != null) {
      final rows = await _db.query(
        'sync_manifest',
        columns: ['last_sync_at'],
        where: 'table_name = ?',
        whereArgs: [table],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return DateTime.parse(rows.first['last_sync_at'] as String).toLocal();
    }
    return _memoryStore[table];
  }

  /// Returns a map of all table → last sync time.
  Future<Map<String, DateTime>> allEntries() async {
    if (_db != null) {
      final rows = await _db.query('sync_manifest');
      return {
        for (final r in rows)
          r['table_name'] as String:
              DateTime.parse(r['last_sync_at'] as String).toLocal(),
      };
    }
    return Map.unmodifiable(_memoryStore);
  }

  // ─────────────────── Write ────────────────────────────────────────────────

  /// Records a successful sync for [table] at [syncedAt].
  Future<void> recordSync(
    String table, {
    required DateTime syncedAt,
    int rowCount = 0,
    String? checksum,
  }) async {
    if (_db != null) {
      await _db.insert(
        'sync_manifest',
        {
          'table_name': table,
          'last_sync_at': syncedAt.toUtc().toIso8601String(),
          'row_count': rowCount,
          'checksum': checksum,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } else {
      _memoryStore[table] = syncedAt;
    }
  }

  /// Removes the sync record for [table] (forces a full sync next time).
  Future<void> resetTable(String table) async {
    if (_db != null) {
      await _db.delete(
        'sync_manifest',
        where: 'table_name = ?',
        whereArgs: [table],
      );
    } else {
      _memoryStore.remove(table);
    }
  }

  /// Clears all sync checkpoints — triggers full sync for every table.
  Future<void> resetAll() async {
    if (_db != null) {
      await _db.delete('sync_manifest');
    } else {
      _memoryStore.clear();
    }
  }

  // ─────────────────── Serialization ───────────────────────────────────────

  Future<String> toJson() async {
    final entries = await allEntries();
    return jsonEncode(
      entries.map((k, v) => MapEntry(k, v.toIso8601String())),
    );
  }
}
