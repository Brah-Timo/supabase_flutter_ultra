import 'dart:async';

import 'package:logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../cache/cache_manager.dart';
import '../core/ultra_config.dart';
import '../sync/sync_engine.dart';
import 'operation_queue.dart';
import 'operation_type.dart';
import 'queued_operation.dart';
import 'retry_strategy.dart';

final _logger = Logger('supabase.ultra.queue.processor');

/// Drains the [OperationQueue] by replaying each operation against Supabase.
///
/// Called automatically:
/// - On reconnect (if [UltraConfig.autoSyncOnReconnect] is true)
/// - By [UltraClient.forceSync]
/// - By [SyncEngine] after a delta sync
///
/// Processes operations sequentially to preserve FIFO ordering and
/// avoid race conditions on the same record.
class QueueProcessor {
  final SupabaseClient _supabase;
  final OperationQueue _queue;
  final CacheManager _cacheManager;
  final SyncEngine _syncEngine;
  final UltraConfig _config;
  final RetryStrategy _retryStrategy;

  bool _processing = false;
  StreamSubscription<void>? _reconnectSubscription;

  QueueProcessor({
    required SupabaseClient supabase,
    required OperationQueue queue,
    required CacheManager cacheManager,
    required SyncEngine syncEngine,
    required UltraConfig config,
    RetryStrategy? retryStrategy,
  })  : _supabase = supabase,
        _queue = queue,
        _cacheManager = cacheManager,
        _syncEngine = syncEngine,
        _config = config,
        _retryStrategy = retryStrategy ??
            RetryStrategy(
              baseDelay: config.baseRetryDelay,
              maxDelay: config.maxRetryDelay,
              maxAttempts: config.maxRetryAttempts,
            );

  // ─────────────────── Processing ──────────────────────────────────────────

  /// Processes all ready operations sequentially.
  ///
  /// Safe to call multiple times — a guard flag prevents concurrent runs.
  Future<ProcessorResult> processAll() async {
    if (_processing) {
      _logger.fine('Queue processor already running — skipping');
      return ProcessorResult.empty;
    }

    _processing = true;
    var succeeded = 0;
    var failed = 0;
    var skipped = 0;

    try {
      final ready = _queue.readyOperations();
      _logger.fine('Processing ${ready.length} queued operations');

      for (final op in ready) {
        final result = await _processOne(op);
        switch (result) {
          case _OpResult.success:
            succeeded++;
            break;
          case _OpResult.retryLater:
            failed++;
            break;
          case _OpResult.deadLettered:
            skipped++;
            break;
        }
      }
    } finally {
      _processing = false;
    }

    _logger.info(
        'Queue drain complete: $succeeded ok, $failed retry, $skipped dead-lettered');
    return ProcessorResult(
      succeeded: succeeded,
      failed: failed,
      deadLettered: skipped,
    );
  }

  Future<_OpResult> _processOne(QueuedOperation op) async {
    try {
      await _execute(op);
      await _queue.markCompleted(op.id);
      // Invalidate cache for this table so next read fetches fresh data
      await _cacheManager.invalidateTable(op.table);
      _logger.fine('✓ Replayed ${op.type.name} on ${op.table} (${op.id})');
      return _OpResult.success;
    } on PostgrestException catch (e) {
      return _handleFailure(op, e, isRetryable: _isRetryablePostgrest(e));
    } catch (e) {
      return _handleFailure(op, e, isRetryable: true);
    }
  }

  Future<_OpResult> _handleFailure(
    QueuedOperation op,
    Object error, {
    required bool isRetryable,
  }) async {
    final newRetryCount = op.retryCount + 1;

    if (!isRetryable || _retryStrategy.isExhausted(newRetryCount)) {
      _logger.warning(
          'Dead-lettering ${op.id} after $newRetryCount attempts: $error');
      await _queue.deadLetter(op.id);
      return _OpResult.deadLettered;
    }

    final nextRetry = _retryStrategy.nextRetryAt(newRetryCount);
    await _queue.markFailed(
      op.id,
      newRetryCount: newRetryCount,
      nextRetryAt: nextRetry,
    );
    _logger.fine(
        '↺ Will retry ${op.id} at $nextRetry (attempt $newRetryCount): $error');
    return _OpResult.retryLater;
  }

  // ─────────────────── Execution ────────────────────────────────────────────

  Future<void> _execute(QueuedOperation op) async {
    final tableRef = _supabase.from(op.table);
    final config = _config.configFor(op.table);

    switch (op.type) {
      case OperationType.insert:
        await tableRef.insert(op.data);
        break;

      case OperationType.update:
        final id = op.data[op.primaryKey] as Object;
        final updateData = Map<String, dynamic>.from(op.data)
          ..remove(op.primaryKey);
        await tableRef.update(updateData).eq(op.primaryKey, id);
        break;

      case OperationType.delete:
        final id = op.data[op.primaryKey] as Object;
        if (config.supportsSoftDelete) {
          await tableRef
              .update({'is_deleted': true}).eq(op.primaryKey, id);
        } else {
          await tableRef.delete().eq(op.primaryKey, id);
        }
        break;

      case OperationType.upsert:
        await tableRef.upsert(op.data);
        break;
    }
  }

  // ─────────────────── Helpers ─────────────────────────────────────────────

  /// Returns `false` for conflict / constraint errors that retrying won't fix.
  bool _isRetryablePostgrest(PostgrestException e) {
    // 23505 = unique_violation, 23503 = foreign_key_violation
    const nonRetryable = {'23505', '23503', '23514', '42P01'};
    return !nonRetryable.contains(e.code);
  }

  Future<void> dispose() async {
    await _reconnectSubscription?.cancel();
  }
}

// ─────────────────── Result types ────────────────────────────────────────────

enum _OpResult { success, retryLater, deadLettered }

/// Summary of a [QueueProcessor.processAll] run.
class ProcessorResult {
  final int succeeded;
  final int failed;
  final int deadLettered;

  const ProcessorResult({
    required this.succeeded,
    required this.failed,
    required this.deadLettered,
  });

  static const empty =
      ProcessorResult(succeeded: 0, failed: 0, deadLettered: 0);

  bool get hasErrors => failed > 0 || deadLettered > 0;

  @override
  String toString() =>
      'ProcessorResult(ok: $succeeded, retry: $failed, dead: $deadLettered)';
}
