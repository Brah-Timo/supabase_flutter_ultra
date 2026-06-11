import 'package:sqflite/sqflite.dart';
import 'queued_operation.dart';

/// Persists the offline operation queue to a SQLite database.
///
/// Survives app kills, crashes, and reboots so no write is ever lost.
///
/// Schema is a single `queued_operations` table ordered by `created_at`
/// so operations are replayed in the exact order they were enqueued.
class QueuePersistence {
  final Database? _db;

  /// If [db] is null (e.g. web build), all methods are no-ops and
  /// the queue lives in memory only.
  QueuePersistence({required Database? db}) : _db = db;

  // ─────────────────── Schema ───────────────────────────────────────────────

  /// Called by [openDatabase] when the queue DB is first created.
  static Future<void> createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS queued_operations (
        id                      TEXT PRIMARY KEY,
        table_name              TEXT NOT NULL,
        operation_type          TEXT NOT NULL,
        data                    TEXT NOT NULL,
        primary_key             TEXT NOT NULL DEFAULT 'id',
        created_at              TEXT NOT NULL,
        retry_count             INTEGER NOT NULL DEFAULT 0,
        next_retry_at           TEXT,
        idempotency_key         TEXT,
        conflict_policy_override TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_queue_created '
      'ON queued_operations(created_at ASC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_queue_retry '
      'ON queued_operations(next_retry_at ASC)',
    );
  }

  // ─────────────────── CRUD ─────────────────────────────────────────────────

  /// Inserts a new [QueuedOperation]. Replaces on id conflict (idempotent).
  Future<void> insert(QueuedOperation op) async {
    await _db?.insert(
      'queued_operations',
      op.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Returns all pending operations ordered by [createdAt] ascending.
  Future<List<QueuedOperation>> loadAll() async {
    if (_db == null) return [];
    final rows = await _db.query(
      'queued_operations',
      orderBy: 'created_at ASC',
    );
    return rows.map(QueuedOperation.fromMap).toList();
  }

  /// Returns operations that are ready for retry right now.
  Future<List<QueuedOperation>> loadReady() async {
    if (_db == null) return [];
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = await _db.query(
      'queued_operations',
      where: 'next_retry_at IS NULL OR next_retry_at <= ?',
      whereArgs: [now],
      orderBy: 'created_at ASC',
    );
    return rows.map(QueuedOperation.fromMap).toList();
  }

  /// Updates retry metadata for an operation after a failed attempt.
  Future<void> updateRetry(QueuedOperation op) async {
    await _db?.update(
      'queued_operations',
      {
        'retry_count': op.retryCount,
        'next_retry_at': op.nextRetryAt?.toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [op.id],
    );
  }

  /// Permanently removes a successfully replayed operation from the queue.
  Future<void> delete(String operationId) async {
    await _db?.delete(
      'queued_operations',
      where: 'id = ?',
      whereArgs: [operationId],
    );
  }

  /// Counts pending operations.
  Future<int> count() async {
    if (_db == null) return 0;
    final result = await _db
        .rawQuery('SELECT COUNT(*) AS c FROM queued_operations');
    return (result.first['c'] as int?) ?? 0;
  }

  /// Removes all entries — used in tests or on sign-out.
  Future<void> clearAll() async {
    await _db?.delete('queued_operations');
  }
}
