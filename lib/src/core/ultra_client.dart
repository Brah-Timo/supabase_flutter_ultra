import 'package:supabase_flutter/supabase_flutter.dart';
import '../cache/cache_manager.dart';
import '../network/connectivity_monitor.dart';
import '../network/network_state.dart';
import '../queue/operation_queue.dart';
import '../queue/queue_processor.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_state.dart';
import '../query/ultra_query_builder.dart';
import '../realtime/ultra_realtime.dart';
import 'ultra_config.dart';

/// The central facade that wraps [SupabaseClient] with offline intelligence.
///
/// Obtain via [SupabaseUltra.instance.client] after initialization.
///
/// ## Key design decisions
/// - **Composition over inheritance** — wraps [SupabaseClient] rather than
///   extending it, so every future Supabase API update remains compatible.
/// - **Zero breaking changes** — the original [raw] client is always
///   accessible for operations that must bypass the offline layer.
///
/// ## Example
/// ```dart
/// final ultra = SupabaseUltra.instance.client;
///
/// // Offline-aware read (cache + queue)
/// final todos = await ultra.ultra('todos')
///     .select()
///     .eq('done', false)
///     .fetch();
///
/// // Direct Supabase access (no cache / queue)
/// final user = ultra.raw.auth.currentUser;
/// ```
class UltraClient {
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final OperationQueue _operationQueue;
  final QueueProcessor _queueProcessor;
  final SyncEngine _syncEngine;
  final ConnectivityMonitor _connectivityMonitor;
  final UltraConfig _config;

  UltraClient._({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required OperationQueue operationQueue,
    required QueueProcessor queueProcessor,
    required SyncEngine syncEngine,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _operationQueue = operationQueue,
        _queueProcessor = queueProcessor,
        _syncEngine = syncEngine,
        _connectivityMonitor = connectivityMonitor,
        _config = config;

  // ─────────────────────── Internal factory ──────────────────────────────────

  /// Creates and wires up all internal subsystems.
  // ignore: prefer_constructors_over_static_methods
  static Future<UltraClient> create({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required OperationQueue operationQueue,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
  }) async {
    final syncEngine = SyncEngine(
      supabase: supabase,
      cacheManager: cacheManager,
      operationQueue: operationQueue,
      connectivityMonitor: connectivityMonitor,
      config: config,
    );

    final queueProcessor = QueueProcessor(
      supabase: supabase,
      queue: operationQueue,
      cacheManager: cacheManager,
      syncEngine: syncEngine,
      config: config,
    );

    final client = UltraClient._(
      supabase: supabase,
      cacheManager: cacheManager,
      operationQueue: operationQueue,
      queueProcessor: queueProcessor,
      syncEngine: syncEngine,
      connectivityMonitor: connectivityMonitor,
      config: config,
    );

    // Wire up auto-sync on reconnect
    if (config.autoSyncOnReconnect) {
      connectivityMonitor.onReconnect.listen((_) async {
        await Future<void>.delayed(config.reconnectSyncDelay);
        await client.forceSync();
      });
    }

    return client;
  }

  // ─────────────────────── Public API ────────────────────────────────────────

  /// Access the original [SupabaseClient] directly — bypasses all
  /// caching and queue logic.
  ///
  /// Use this for:
  /// - Auth operations (`raw.auth.signIn(...)`)
  /// - Storage (`raw.storage.from('bucket').upload(...)`)
  /// - Anything that must never be queued or cached
  SupabaseClient get raw => _supabase;

  /// Convenience accessor for the GoTrue auth client.
  GoTrueClient get auth => _supabase.auth;

  /// Returns an [UltraQueryBuilder] for [table] with full offline support.
  ///
  /// ```dart
  /// final rows = await ultra.ultra('todos')
  ///     .select('id, title, done')
  ///     .eq('done', false)
  ///     .order('created_at')
  ///     .limit(20)
  ///     .fetch();
  /// ```
  UltraQueryBuilder ultra(String table) {
    return UltraQueryBuilder(
      table: table,
      supabase: _supabase,
      cacheManager: _cacheManager,
      operationQueue: _operationQueue,
      connectivityMonitor: _connectivityMonitor,
      config: _config,
    );
  }

  /// Reactively emits the current [SyncState] as the engine works.
  Stream<SyncState> get syncStateStream => _syncEngine.stateStream;

  /// The most recent [SyncState] without subscribing to the stream.
  SyncState get syncState => _syncEngine.currentState;

  /// Manually triggers a full sync cycle regardless of connectivity state.
  ///
  /// Returns a [SyncResult] summarising what happened.
  Future<SyncResult> forceSync() => _syncEngine.sync();

  /// Reactively emits the number of operations waiting in the offline queue.
  Stream<int> get pendingOperationsCount =>
      _operationQueue.pendingCountStream;

  /// Snapshot of how many operations are currently queued.
  Future<int> get pendingOperationsCountSnapshot =>
      _operationQueue.pendingCount();

  /// Clears all cached data. Useful after sign-out.
  Future<void> clearCache() => _cacheManager.clearAll();

  /// Invalidates cached entries for a single [table].
  Future<void> invalidateTable(String table) =>
      _cacheManager.invalidateTable(table);

  /// Returns a realtime subscription helper with offline event buffering.
  UltraRealtime get realtime => UltraRealtime(
        supabase: _supabase,
        cacheManager: _cacheManager,
        connectivityMonitor: _connectivityMonitor,
        config: _config,
      );

  /// Current network state (online / offline / weak).
  Stream<NetworkState> get networkStateStream =>
      _connectivityMonitor.stateStream;

  /// Whether the device currently appears to be online.
  bool get isOnline => _connectivityMonitor.isOnline;

  /// The [UltraConfig] this client was created with.
  UltraConfig get config => _config;

  /// Disposes all internal resources. Call on app shutdown.
  Future<void> dispose() async {
    await _queueProcessor.dispose();
    await _syncEngine.dispose();
    await _connectivityMonitor.dispose();
  }
}
