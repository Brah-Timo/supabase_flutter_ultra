import 'dart:async';
import 'package:logging/logging.dart';
import 'package:rxdart/rxdart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../cache/cache_manager.dart';
import '../conflict/conflict_resolver.dart';
import '../core/ultra_config.dart';
import '../network/connectivity_monitor.dart';
import '../queue/operation_queue.dart';
import '../queue/queue_processor.dart';
import 'delta_sync.dart';
import 'sync_manifest.dart';
import 'sync_scheduler.dart';
import 'sync_state.dart';

final _logger = Logger('supabase.ultra.sync');

/// Orchestrates the full sync lifecycle:
/// 1. Drain the offline [OperationQueue] via [QueueProcessor].
/// 2. Pull server changes via [DeltaSync].
/// 3. Emit [SyncState] updates throughout.
/// 4. Schedule periodic syncs via [SyncScheduler].
class SyncEngine {
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final OperationQueue _operationQueue;
  final ConnectivityMonitor _connectivityMonitor;
  final UltraConfig _config;

  late final QueueProcessor _queueProcessor;
  late final ConflictResolver _conflictResolver;
  late final SyncManifest _manifest;
  late final DeltaSync _deltaSync;
  late final SyncScheduler _scheduler;

  final BehaviorSubject<SyncState> _stateSubject =
      BehaviorSubject.seeded(SyncState.initial);

  bool _syncing = false;
  StreamSubscription<bool>? _connectivitySub;

  SyncEngine({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required OperationQueue operationQueue,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _operationQueue = operationQueue,
        _connectivityMonitor = connectivityMonitor,
        _config = config {
    _conflictResolver = ConflictResolver(config: config);
    _manifest = SyncManifest(db: null); // db injected after init

    _queueProcessor = QueueProcessor(
      supabase: supabase,
      queue: operationQueue,
      cacheManager: cacheManager,
      syncEngine: this,
      config: config,
    );

    _deltaSync = DeltaSync(
      supabase: supabase,
      cacheManager: cacheManager,
      manifest: _manifest,
      conflictResolver: _conflictResolver,
      config: config,
    );

    _scheduler = SyncScheduler(
      syncEngine: this,
      interval: config.periodicSyncInterval,
    );

    // Pause/resume scheduler based on connectivity
    _connectivitySub = connectivityMonitor.isOnlineStream.listen((online) {
      if (online) {
        _scheduler.resume();
      } else {
        _scheduler.pause();
        _stateSubject.add(
          _stateSubject.value.copyWith(status: SyncStatus.offline),
        );
      }
    });

    _scheduler.start();
  }

  // ─────────────────── State ────────────────────────────────────────────────

  /// Stream of [SyncState] updates.
  Stream<SyncState> get stateStream => _stateSubject.stream;

  /// The current sync state (snapshot).
  SyncState get currentState => _stateSubject.value;

  // ─────────────────── Sync ────────────────────────────────────────────────

  /// Runs a full sync cycle:
  /// 1. Replay queued offline operations.
  /// 2. Pull delta changes from the server.
  ///
  /// Safe to call concurrently — a guard ensures only one cycle runs at a time.
  Future<SyncResult> sync({List<String> tables = const []}) async {
    if (_syncing) {
      _logger.fine('Sync already in progress — skipping');
      return SyncResult.failure('Sync already running', Duration.zero);
    }

    if (!_connectivityMonitor.isOnline) {
      _stateSubject.add(
        _stateSubject.value.copyWith(status: SyncStatus.offline),
      );
      return SyncResult.failure('Device is offline', Duration.zero);
    }

    _syncing = true;
    final stopwatch = Stopwatch()..start();

    _stateSubject.add(
      _stateSubject.value.copyWith(status: SyncStatus.syncing),
    );

    try {
      // Step 1: Drain offline queue
      _logger.fine('Step 1: Draining offline queue…');
      final queueResult = await _queueProcessor.processAll();

      // Step 2: Delta sync from server
      _logger.fine('Step 2: Running delta sync for ${tables.length} tables…');
      final deltaResult = await _deltaSync.sync(tables);

      stopwatch.stop();

      final hasErrors =
          queueResult.hasErrors || deltaResult.hasErrors;

      final newState = _stateSubject.value.copyWith(
        status: hasErrors
            ? SyncStatus.completedWithErrors
            : SyncStatus.completed,
        lastSyncAt: DateTime.now(),
        operationsProcessed: queueResult.succeeded,
        conflictsDetected: deltaResult.totalConflicts,
        conflictsResolved: deltaResult.totalConflicts,
        errorMessage: null,
      );

      _stateSubject.add(newState);

      final result = SyncResult(
        success: !hasErrors,
        operationsReplayed: queueResult.succeeded,
        operationsFailed: queueResult.failed,
        conflictsDetected: deltaResult.totalConflicts,
        conflictsResolved: deltaResult.totalConflicts,
        duration: stopwatch.elapsed,
      );

      _logger.info('Sync complete: $result');
      return result;
    } catch (e, st) {
      stopwatch.stop();
      _logger.severe('Sync failed: $e', e, st);

      _stateSubject.add(
        _stateSubject.value.copyWith(
          status: SyncStatus.error,
          errorMessage: e.toString(),
        ),
      );

      return SyncResult.failure(e.toString(), stopwatch.elapsed);
    } finally {
      _syncing = false;
    }
  }

  // ─────────────────── Lifecycle ────────────────────────────────────────────

  Future<void> dispose() async {
    _scheduler.dispose();
    await _connectivitySub?.cancel();
    await _stateSubject.close();
  }
}
