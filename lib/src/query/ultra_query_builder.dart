import 'package:logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../cache/cache_manager.dart';
import '../core/ultra_config.dart';
import '../core/ultra_exceptions.dart';
import '../network/connectivity_monitor.dart';
import '../queue/operation_queue.dart';
import 'ultra_filter_builder.dart';

final _logger = Logger('supabase.ultra.query');
const _uuid = Uuid();

/// The offline-aware query builder returned by [UltraClient.ultra].
///
/// Mirrors the Supabase [PostgrestQueryBuilder] API as closely as possible
/// so migration is just changing `.from(table)` to `.ultra(table)`.
///
/// ## Reads
/// All `.select()` calls go through the [QueryInterceptor] which applies
/// the [CachePolicy] configured for this table.
///
/// ## Writes
/// - **Online**: delegates directly to Supabase.
/// - **Offline**: enqueues to [OperationQueue], applies optimistic update
///   to the local cache so the UI updates instantly.
class UltraQueryBuilder {
  final String _table;
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final OperationQueue _operationQueue;
  final ConnectivityMonitor _connectivityMonitor;
  final UltraConfig _config;

  String? _selectColumns;
  final Map<String, dynamic> _filters = {};
  int? _limit;
  String? _orderBy;
  bool _orderAscending = true;

  UltraQueryBuilder({
    required String table,
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required OperationQueue operationQueue,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
  })  : _table = table,
        _supabase = supabase,
        _cacheManager = cacheManager,
        _operationQueue = operationQueue,
        _connectivityMonitor = connectivityMonitor,
        _config = config;

  // ─────────────────── Read chain ───────────────────────────────────────────

  /// Specifies which columns to retrieve.
  UltraFilterBuilder select([String columns = '*']) {
    _selectColumns = columns;
    return UltraFilterBuilder(
      table: _table,
      supabase: _supabase,
      cacheManager: _cacheManager,
      operationQueue: _operationQueue,
      connectivityMonitor: _connectivityMonitor,
      config: _config,
      filters: Map.from(_filters),
      select: _selectColumns,
      limit: _limit,
      orderBy: _orderBy,
      orderAscending: _orderAscending,
    );
  }

  // ─────────────────── Shortcut read (no filter) ────────────────────────────

  UltraFilterBuilder eq(String column, dynamic value) {
    _filters['$column:='] = value;
    return select();
  }

  UltraFilterBuilder order(String column, {bool ascending = true}) {
    _orderBy = column;
    _orderAscending = ascending;
    return select();
  }

  UltraFilterBuilder limit(int count) {
    _limit = count;
    return select();
  }

  // ─────────────────── Writes ───────────────────────────────────────────────

  /// Inserts [data] into the table.
  ///
  /// - **Online**: sends directly to Supabase.
  /// - **Offline**: queues the operation and applies an optimistic update.
  Future<UltraWriteResult> insert(Map<String, dynamic> data) async {
    final config = _config.configFor(_table);
    final pk = config.primaryKey;

    // Ensure the record has a primary key for offline tracking
    final record = Map<String, dynamic>.from(data);
    if (!record.containsKey(pk)) {
      record[pk] = _uuid.v4();
    }

    if (_connectivityMonitor.isOnline) {
      try {
        await _supabase.from(_table).insert(record);
        await _cacheManager.invalidateTable(_table);
        _logger.fine('INSERT online: $_table[${record[pk]}]');
        return UltraWriteResult(
          operationId: null,
          isQueued: false,
          localId: record[pk],
        );
      } catch (e) {
        _logger.warning('INSERT failed online — queueing: $e');
        // Fall through to offline path
      }
    }

    // Offline (or online-failed) path
    return _queueInsert(record, pk, config);
  }

  /// Updates matching rows with [data].
  ///
  /// Requires [data] to contain the primary key field.
  Future<UltraWriteResult> update(
    Map<String, dynamic> data, {
    String? matchColumn,
    dynamic matchValue,
  }) async {
    final config = _config.configFor(_table);
    final pk = matchColumn ?? config.primaryKey;
    final id = matchValue ?? data[pk];

    if (id == null) {
      throw UltraException(
          'update() requires the primary key field "$pk" in data '
          'or matchColumn + matchValue parameters.');
    }

    if (_connectivityMonitor.isOnline) {
      try {
        await _supabase.from(_table).update(data).eq(pk, id as Object);
        await _cacheManager.invalidateTable(_table);
        _logger.fine('UPDATE online: $_table[$id]');
        return UltraWriteResult(
          operationId: null,
          isQueued: false,
          localId: id,
        );
      } catch (e) {
        _logger.warning('UPDATE failed online — queueing: $e');
      }
    }

    // Offline path
    final opId = await _operationQueue.enqueueUpdate(
      table: _table,
      data: {...data, pk: id},
      primaryKey: pk,
    );

    await _cacheManager.applyOptimisticUpdate(
      table: _table,
      primaryKey: pk,
      id: id,
      updates: data,
      operationType: 'update',
    );

    _logger.fine('UPDATE queued: $_table[$id] (op: $opId)');
    return UltraWriteResult(
      operationId: opId,
      isQueued: true,
      localId: id,
    );
  }

  /// Deletes the row identified by [id] from the table.
  Future<UltraWriteResult> delete({
    required dynamic id,
    String? primaryKey,
  }) async {
    final config = _config.configFor(_table);
    final pk = primaryKey ?? config.primaryKey;

    if (_connectivityMonitor.isOnline) {
      try {
        if (config.supportsSoftDelete) {
          await _supabase
              .from(_table)
              .update({'is_deleted': true}).eq(pk, id as Object);
        } else {
          await _supabase.from(_table).delete().eq(pk, id as Object);
        }
        await _cacheManager.invalidateTable(_table);
        _logger.fine('DELETE online: $_table[$id]');
        return UltraWriteResult(
          operationId: null,
          isQueued: false,
          localId: id,
        );
      } catch (e) {
        _logger.warning('DELETE failed online — queueing: $e');
      }
    }

    // Offline path
    final opId = await _operationQueue.enqueueDelete(
      table: _table,
      id: id,
      primaryKey: pk,
    );

    await _cacheManager.applyOptimisticUpdate(
      table: _table,
      primaryKey: pk,
      id: id,
      updates: {pk: id},
      operationType: 'delete',
    );

    _logger.fine('DELETE queued: $_table[$id] (op: $opId)');
    return UltraWriteResult(
      operationId: opId,
      isQueued: true,
      localId: id,
    );
  }

  /// Upserts [data] (insert-or-update).
  Future<UltraWriteResult> upsert(Map<String, dynamic> data) async {
    final config = _config.configFor(_table);
    final pk = config.primaryKey;
    final record = Map<String, dynamic>.from(data);
    if (!record.containsKey(pk)) {
      record[pk] = _uuid.v4();
    }

    if (_connectivityMonitor.isOnline) {
      try {
        await _supabase.from(_table).upsert(record);
        await _cacheManager.invalidateTable(_table);
        return UltraWriteResult(
          operationId: null,
          isQueued: false,
          localId: record[pk],
        );
      } catch (e) {
        _logger.warning('UPSERT failed online — queueing: $e');
      }
    }

    final opId = await _operationQueue.enqueueUpsert(
      table: _table,
      data: record,
      primaryKey: pk,
    );

    await _cacheManager.applyOptimisticUpdate(
      table: _table,
      primaryKey: pk,
      id: record[pk],
      updates: record,
      operationType: 'insert',
    );

    return UltraWriteResult(
      operationId: opId,
      isQueued: true,
      localId: record[pk],
    );
  }

  // ─────────────────── Helpers ─────────────────────────────────────────────

  Future<UltraWriteResult> _queueInsert(
    Map<String, dynamic> record,
    String pk,
    TableSyncConfig config,
  ) async {
    final opId = await _operationQueue.enqueueInsert(
      table: _table,
      data: record,
      primaryKey: pk,
    );

    await _cacheManager.applyOptimisticUpdate(
      table: _table,
      primaryKey: pk,
      id: record[pk],
      updates: record,
      operationType: 'insert',
    );

    _logger.fine('INSERT queued: $_table[${record[pk]}] (op: $opId)');
    return UltraWriteResult(
      operationId: opId,
      isQueued: true,
      localId: record[pk],
    );
  }
}

// ─────────────────── Write result ────────────────────────────────────────────

/// Result of an offline-aware write operation.
class UltraWriteResult {
  /// The queue operation ID, or `null` if executed online.
  final String? operationId;

  /// Whether the operation was queued (offline) rather than executed.
  final bool isQueued;

  /// The primary key of the affected record (generated locally if needed).
  final dynamic localId;

  const UltraWriteResult({
    required this.operationId,
    required this.isQueued,
    required this.localId,
  });

  @override
  String toString() =>
      'UltraWriteResult(id: $localId, queued: $isQueued, opId: $operationId)';
}
