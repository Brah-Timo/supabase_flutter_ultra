# Configuration

All configuration for `supabase_flutter_ultra` is done through `UltraConfig` (global defaults) and `TableSyncConfig` (per-table overrides), both passed to `SupabaseUltra.initialize()`.

---

## UltraConfig

```dart
UltraConfig({
  CachePolicy defaultCachePolicy = CachePolicy.conservative,
  Duration periodicSyncInterval = const Duration(minutes: 5),
  int maxQueueSize = 1000,
  int maxRetryAttempts = 5,
  RetryStrategy retryStrategy = RetryStrategy.defaultStrategy,
  ConflictPolicy defaultConflictPolicy = ConflictPolicy.serverWins,
  ConflictHandler? customConflictHandler,
  Duration reachabilityCheckInterval = const Duration(seconds: 30),
  Duration reachabilityTimeout = const Duration(seconds: 5),
  bool enableLogging = false,
  LogLevel logLevel = LogLevel.info,
  Map<String, TableSyncConfig> tableConfigs = const {},
})
```

### Parameters Reference

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `defaultCachePolicy` | `CachePolicy` | `conservative` | Cache policy applied to tables with no explicit override |
| `periodicSyncInterval` | `Duration` | `5 minutes` | How often the background sync scheduler runs. Set to `Duration.zero` to disable |
| `maxQueueSize` | `int` | `1000` | Maximum offline write operations that can queue before new writes throw `QueueFullException` |
| `maxRetryAttempts` | `int` | `5` | Maximum number of retry attempts per queued operation before it is moved to the dead-letter queue |
| `retryStrategy` | `RetryStrategy` | `defaultStrategy` | How to compute delays between retry attempts |
| `defaultConflictPolicy` | `ConflictPolicy` | `serverWins` | Conflict resolution policy for tables with no explicit override |
| `customConflictHandler` | `ConflictHandler?` | `null` | Async callback for `ConflictPolicy.custom` — receives local + server record, returns the winner |
| `reachabilityCheckInterval` | `Duration` | `30 seconds` | How often `ReachabilityChecker` pings the Supabase endpoint |
| `reachabilityTimeout` | `Duration` | `5 seconds` | HTTP timeout for each reachability HEAD request |
| `enableLogging` | `bool` | `false` | Enable `package:logging` output from all Ultra subsystems |
| `logLevel` | `LogLevel` | `info` | Minimum log level (debug, info, warning, severe) |
| `tableConfigs` | `Map<String, TableSyncConfig>` | `{}` | Per-table configuration overrides |

---

## TableSyncConfig

Overrides global `UltraConfig` defaults for a specific table.

```dart
TableSyncConfig({
  CachePolicy? cachePolicy,
  ConflictPolicy? conflictPolicy,
  String? updatedAtField,
  String primaryKey = 'id',
  bool syncEnabled = true,
  int? maxCacheEntries,
  Duration? cacheTtlOverride,
})
```

### Parameters Reference

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `cachePolicy` | `CachePolicy?` | Global default | Cache policy for this table only. `null` = use global |
| `conflictPolicy` | `ConflictPolicy?` | Global default | Conflict resolution for this table. `null` = use global |
| `updatedAtField` | `String?` | `null` | Column used as the delta-sync cursor (e.g. `'updated_at'`). Without this, Ultra performs a full table sync |
| `primaryKey` | `String` | `'id'` | Primary key column name for conflict detection and queue replay |
| `syncEnabled` | `bool` | `true` | Set to `false` to exclude this table from periodic background sync |
| `maxCacheEntries` | `int?` | `null` | Maximum number of cache entries to store for this table before LRU eviction |
| `cacheTtlOverride` | `Duration?` | `null` | Overrides the TTL from the `CachePolicy` for this table specifically |

---

## ConflictHandler Typedef

```dart
typedef ConflictHandler = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> localRecord,
  Map<String, dynamic> serverRecord,
);
```

Used with `ConflictPolicy.custom`. Your handler receives both versions and returns the record that should win.

```dart
Future<Map<String, dynamic>> myMerge(local, server) async {
  // Keep the higher 'score' value from either side
  return {
    ...server,
    'score': max(local['score'] as int, server['score'] as int),
  };
}

UltraConfig(
  defaultConflictPolicy: ConflictPolicy.custom,
  customConflictHandler: myMerge,
)
```

---

## Complete Configuration Example

```dart
await SupabaseUltra.initialize(
  supabaseUrl: 'https://xyzxyz.supabase.co',
  supabaseAnonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...',

  config: UltraConfig(
    // ── Global Defaults ──────────────────────────────────────────
    defaultCachePolicy: CachePolicy.conservative,
    defaultConflictPolicy: ConflictPolicy.lastWriteWins,

    // ── Background Sync ──────────────────────────────────────────
    periodicSyncInterval: const Duration(minutes: 3),

    // ── Offline Queue ────────────────────────────────────────────
    maxQueueSize: 500,
    maxRetryAttempts: 7,
    retryStrategy: RetryStrategy.defaultStrategy,

    // ── Network ──────────────────────────────────────────────────
    reachabilityCheckInterval: const Duration(seconds: 20),
    reachabilityTimeout: const Duration(seconds: 8),

    // ── Logging ──────────────────────────────────────────────────
    enableLogging: true,
    logLevel: LogLevel.fine, // verbose

    // ── Per-table Config ─────────────────────────────────────────
    tableConfigs: {
      // Todos: aggressive cache, delta sync on updated_at
      'todos': TableSyncConfig(
        cachePolicy: CachePolicy.aggressive,
        updatedAtField: 'updated_at',
        conflictPolicy: ConflictPolicy.lastWriteWins,
        primaryKey: 'id',
      ),

      // Messages: never cache, always fresh
      'messages': TableSyncConfig(
        cachePolicy: CachePolicy.noCache,
        conflictPolicy: ConflictPolicy.serverWins,
        syncEnabled: false, // exclude from periodic sync
      ),

      // User profiles: cache up to 200 entries, 24h TTL
      'profiles': TableSyncConfig(
        cachePolicy: CachePolicy.aggressive,
        updatedAtField: 'updated_at',
        maxCacheEntries: 200,
        cacheTtlOverride: const Duration(hours: 24),
      ),

      // Posts: custom conflict merge
      'posts': TableSyncConfig(
        cachePolicy: CachePolicy.staleWhileRevalidate,
        conflictPolicy: ConflictPolicy.fieldLevelMerge,
        updatedAtField: 'updated_at',
      ),
    },
  ),
);
```

---

## Accessing Config at Runtime

```dart
final config = SupabaseUltra.instance.client.config;

// Global defaults
print(config.defaultCachePolicy);
print(config.periodicSyncInterval);
print(config.maxQueueSize);

// Table-specific config (falls back to global if not set)
final todosConfig = config.configFor('todos');
print(todosConfig.cachePolicy);
print(todosConfig.updatedAtField);
```

The helper `config.configFor(table)` merges global defaults with any `TableSyncConfig` override, so you always get a fully-resolved config for a given table.

---

## RetryStrategy Configuration

`RetryStrategy` controls how the queue waits between failed attempts:

```dart
// Built-in presets
RetryStrategy.defaultStrategy  // Exponential backoff with jitter, 5 retries max
RetryStrategy.conservative      // Longer delays, fewer attempts
RetryStrategy.noRetry           // Give up immediately after first failure

// Custom
final strategy = RetryStrategy(
  type: RetryStrategyType.exponential,
  initialDelay: const Duration(seconds: 2),
  maxDelay: const Duration(minutes: 10),
  multiplier: 2.0,
  jitter: true,
);
```

See [Offline Queue — Retry Strategy](05-offline-queue.md#retry-strategy) for details.

---

## Logging Setup

```dart
import 'package:logging/logging.dart';

// Enable logging BEFORE calling SupabaseUltra.initialize()
Logger.root.level = Level.ALL;
Logger.root.onRecord.listen((record) {
  print('[${record.level.name}] ${record.loggerName}: ${record.message}');
});

await SupabaseUltra.initialize(
  supabaseUrl: '...',
  supabaseAnonKey: '...',
  config: UltraConfig(enableLogging: true, logLevel: LogLevel.fine),
);
```

Logger names used by Ultra subsystems:

| Logger Name | Subsystem |
|-------------|-----------|
| `supabase.ultra.cache` | CacheManager |
| `supabase.ultra.queue` | OperationQueue |
| `supabase.ultra.sync` | SyncEngine |
| `supabase.ultra.delta_sync` | DeltaSync |
| `supabase.ultra.sync.scheduler` | SyncScheduler |
| `supabase.ultra.conflict` | ConflictResolver |
| `supabase.ultra.realtime` | UltraRealtime |
| `supabase.ultra.realtime.reconciler` | RealtimeReconciler |
| `supabase.ultra.network` | ConnectivityMonitor |
| `supabase.ultra.reachability` | ReachabilityChecker |
