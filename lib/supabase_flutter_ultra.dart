/// supabase_flutter_ultra — Offline-First Superpowers for Supabase
///
/// Drop-in wrapper around the `supabase_flutter` package that adds:
/// - Intelligent multi-strategy caching (LRU + TTL)
/// - Offline write queue with persistent retry
/// - Delta sync on reconnect
/// - Multi-strategy conflict resolution
/// - Buffered realtime events during offline periods
///
/// ## Quick Start
/// ```dart
/// await SupabaseUltra.initialize(
///   url: 'https://your-project.supabase.co',
///   anonKey: 'your-anon-key',
///   config: UltraConfig(
///     defaultCachePolicy: CachePolicy(
///       maxAge: Duration(hours: 2),
///       strategy: CacheStrategy.cacheFirstThenNetwork,
///     ),
///     defaultConflictPolicy: ConflictPolicy.lastWriteWins,
///     autoSyncOnReconnect: true,
///   ),
/// );
///
/// final ultra = SupabaseUltra.instance.client;
/// final todos = await ultra.ultra('todos').select().eq('done', false).fetch();
/// ```
library supabase_flutter_ultra;

// Cache
export 'src/cache/adapters/memory_cache_adapter.dart';
export 'src/cache/adapters/sqlite_cache_adapter.dart';
export 'src/cache/cache_entry.dart';
export 'src/cache/cache_manager.dart';
export 'src/cache/cache_policy.dart';
export 'src/cache/cache_storage.dart';
export 'src/cache/eviction/lru_eviction.dart';
export 'src/cache/eviction/ttl_eviction.dart';

// Conflict
export 'src/conflict/conflict_policy.dart';
export 'src/conflict/conflict_resolver.dart';
export 'src/conflict/strategies/client_wins_strategy.dart';
export 'src/conflict/strategies/custom_merge_strategy.dart';
export 'src/conflict/strategies/field_level_merge_strategy.dart';
export 'src/conflict/strategies/last_write_wins_strategy.dart';
export 'src/conflict/strategies/server_wins_strategy.dart';
export 'src/conflict/vector_clock.dart';

// Core
export 'src/core/ultra_client.dart';
export 'src/core/ultra_config.dart';
export 'src/core/ultra_exceptions.dart';
export 'src/core/ultra_initializer.dart';

// Models
export 'src/models/conflict_record.dart';
export 'src/models/local_record.dart';
export 'src/models/sync_metadata.dart';

// Network
export 'src/network/connectivity_monitor.dart';
export 'src/network/network_state.dart';
export 'src/network/reachability_checker.dart';

// Query
export 'src/query/query_interceptor.dart';
export 'src/query/ultra_filter_builder.dart';
export 'src/query/ultra_query_builder.dart';

// Queue
export 'src/queue/operation_queue.dart';
export 'src/queue/operation_type.dart';
export 'src/queue/queue_persistence.dart';
export 'src/queue/queue_processor.dart';
export 'src/queue/queued_operation.dart';
export 'src/queue/retry_strategy.dart';

// Realtime
export 'src/realtime/event_buffer.dart';
export 'src/realtime/realtime_reconciler.dart';
export 'src/realtime/ultra_realtime.dart';

// Sync
export 'src/sync/delta_sync.dart';
export 'src/sync/sync_engine.dart';
export 'src/sync/sync_manifest.dart';
export 'src/sync/sync_scheduler.dart';
export 'src/sync/sync_state.dart';

// Utils
export 'src/utils/id_generator.dart';
export 'src/utils/serialization_helper.dart';
export 'src/utils/timestamp_utils.dart';
