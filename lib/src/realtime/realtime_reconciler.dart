import 'package:logging/logging.dart';
import '../cache/cache_manager.dart';
import 'event_buffer.dart';

final _logger = Logger('supabase.ultra.realtime.reconciler');

/// Replays buffered realtime events into the local cache after reconnect.
///
/// When the device comes back online, buffered events are processed
/// in order to bring the local cache as close to server state as possible
/// without requiring a full sync for every table.
class RealtimeReconciler {
  final CacheManager _cacheManager;

  const RealtimeReconciler({required CacheManager cacheManager})
      : _cacheManager = cacheManager;

  /// Replays all [events] into the cache for their respective tables.
  ///
  /// Events are applied in their original buffered order (oldest first)
  /// so that the final cache state matches what would have happened
  /// in real time.
  Future<ReconciliationResult> reconcile(
    List<BufferedRealtimeEvent> events,
  ) async {
    if (events.isEmpty) return ReconciliationResult.empty;

    var applied = 0;
    var skipped = 0;

    for (final event in events) {
      try {
        await _applyEvent(event);
        applied++;
      } catch (e) {
        _logger.warning('Failed to reconcile event $event: $e');
        skipped++;
      }
    }

    _logger.fine(
        'Reconciled ${events.length} events: $applied applied, $skipped skipped');
    return ReconciliationResult(applied: applied, skipped: skipped);
  }

  Future<void> _applyEvent(BufferedRealtimeEvent event) async {
    switch (event.eventType.toUpperCase()) {
      case 'INSERT':
        await _cacheManager.applyOptimisticUpdate(
          table: event.channel,
          primaryKey: 'id',
          id: event.record['id'],
          updates: event.record,
          operationType: 'insert',
        );
        break;

      case 'UPDATE':
        await _cacheManager.applyOptimisticUpdate(
          table: event.channel,
          primaryKey: 'id',
          id: event.record['id'],
          updates: event.record,
          operationType: 'update',
        );
        break;

      case 'DELETE':
        await _cacheManager.applyOptimisticUpdate(
          table: event.channel,
          primaryKey: 'id',
          id: event.record['id'],
          updates: event.record,
          operationType: 'delete',
        );
        break;

      default:
        _logger.warning('Unknown realtime event type: ${event.eventType}');
    }
  }
}

class ReconciliationResult {
  final int applied;
  final int skipped;

  const ReconciliationResult({
    required this.applied,
    required this.skipped,
  });

  static const empty = ReconciliationResult(applied: 0, skipped: 0);
}
