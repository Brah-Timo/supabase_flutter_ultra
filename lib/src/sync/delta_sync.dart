import 'package:logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../cache/cache_manager.dart';
import '../conflict/conflict_resolver.dart';
import '../core/ultra_config.dart';
import 'sync_manifest.dart';

final _logger = Logger('supabase.ultra.delta_sync');

/// Fetches only rows that changed on the server since the last sync.
///
/// Uses `updated_at > lastSyncAt` filters (configurable per table via
/// [TableSyncConfig.updatedAtField]) so only deltas travel over the wire —
/// not full table downloads.
///
/// ## Protocol
/// 1. Read [SyncManifest] to find `lastSyncAt` for each table.
/// 2. Query Supabase for rows where `updatedAtField > lastSyncAt`.
/// 3. For each returned row, check if we have a conflicting local version.
/// 4. Resolve conflicts via [ConflictResolver].
/// 5. Merge server rows into the local cache.
/// 6. Update [SyncManifest] with the new checkpoint.
class DeltaSync {
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final SyncManifest _manifest;
  final ConflictResolver _conflictResolver;
  final UltraConfig _config;

  DeltaSync({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required SyncManifest manifest,
    required ConflictResolver conflictResolver,
    required UltraConfig config,
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _manifest = manifest,
        _conflictResolver = conflictResolver,
        _config = config;

  // ─────────────────── Public API ───────────────────────────────────────────

  /// Syncs [tables] against the server.
  ///
  /// If [tables] is empty, only syncs tables that have a cached entry.
  /// Returns a [DeltaSyncResult] with per-table statistics.
  Future<DeltaSyncResult> sync(List<String> tables) async {
    final results = <String, TableSyncStats>{};

    for (final table in tables) {
      try {
        final stats = await _syncTable(table);
        results[table] = stats;
        _logger.fine(
            'Delta sync $table: ${stats.rowsFetched} fetched, '
            '${stats.conflictsResolved} conflicts resolved');
      } catch (e, st) {
        _logger.warning('Delta sync failed for $table: $e', e, st);
        results[table] = TableSyncStats.failed(error: e.toString());
      }
    }

    return DeltaSyncResult(tableStats: results);
  }

  // ─────────────────── Per-table sync ──────────────────────────────────────

  Future<TableSyncStats> _syncTable(String table) async {
    final tableConfig = _config.configFor(table);
    final updatedAtField = tableConfig.updatedAtField;

    // Determine the checkpoint
    final lastSync = await _manifest.lastSyncAt(table);
    final syncStart = DateTime.now().toUtc();

    // Build the query
    late List<Map<String, dynamic>> serverRows;

    if (updatedAtField != null && lastSync != null) {
      // Delta query — only changed rows
      serverRows = await _supabase
          .from(table)
          .select()
          .gt(updatedAtField, lastSync.toIso8601String())
          .order(updatedAtField)
          .limit(1000)
          .then((r) => List<Map<String, dynamic>>.from(r as List));
    } else {
      // Full sync (first run or no updatedAt field)
      serverRows = await _supabase
          .from(table)
          .select()
          .limit(5000)
          .then((r) => List<Map<String, dynamic>>.from(r as List));
    }

    if (serverRows.isEmpty) {
      await _manifest.recordSync(table, syncedAt: syncStart);
      return TableSyncStats(rowsFetched: 0, conflictsResolved: 0);
    }

    // Merge server rows into cache
    var conflicts = 0;
    final primaryKey = tableConfig.primaryKey;

    for (final serverRow in serverRows) {
      final id = serverRow[primaryKey];
      // Check if we have a locally modified version that conflicts
      final resolved = await _conflictResolver.resolve(
        table: table,
        recordId: id,
        serverRecord: serverRow,
        config: tableConfig,
      );

      if (resolved.hadConflict) conflicts++;
    }

    // Write merged results into cache by invalidating and letting
    // next read populate from server — simplest correct approach.
    await _cacheManager.invalidateTable(table);

    // Record checkpoint
    await _manifest.recordSync(
      table,
      syncedAt: syncStart,
      rowCount: serverRows.length,
    );

    return TableSyncStats(
      rowsFetched: serverRows.length,
      conflictsResolved: conflicts,
    );
  }
}

// ─────────────────── Result types ────────────────────────────────────────────

class TableSyncStats {
  final int rowsFetched;
  final int conflictsResolved;
  final String? error;
  final bool success;

  const TableSyncStats({
    required this.rowsFetched,
    required this.conflictsResolved,
    this.error,
    this.success = true,
  });

  factory TableSyncStats.failed({required String error}) => TableSyncStats(
        rowsFetched: 0,
        conflictsResolved: 0,
        error: error,
        success: false,
      );
}

class DeltaSyncResult {
  final Map<String, TableSyncStats> tableStats;

  const DeltaSyncResult({required this.tableStats});

  int get totalRowsFetched =>
      tableStats.values.fold(0, (sum, s) => sum + s.rowsFetched);

  int get totalConflicts =>
      tableStats.values.fold(0, (sum, s) => sum + s.conflictsResolved);

  bool get hasErrors =>
      tableStats.values.any((s) => s.success == false);

  @override
  String toString() =>
      'DeltaSyncResult(tables: ${tableStats.length}, '
      'rows: $totalRowsFetched, conflicts: $totalConflicts)';
}
