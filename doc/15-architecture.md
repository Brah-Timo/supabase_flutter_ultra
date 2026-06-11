# Architecture

This document describes the overall architecture of `supabase_flutter_ultra`, the data flow between subsystems, and the design decisions that shaped the package.

---

## System Overview

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                            Flutter Application                               │
│  Widget / Repository  ──────►  UltraClient  ◄──────  SyncState Stream       │
└─────────────────────────────────────┬───────────────────────────────────────┘
                                      │
                        ┌─────────────┼─────────────┐
                        │             │             │
                        ▼             ▼             ▼
               UltraQueryBuilder  UltraRealtime  forceSync()
                        │             │             │
              ┌─────────┴──┐    ┌─────┴──┐   ┌─────┴──────┐
              │             │    │        │   │            │
              ▼             ▼    ▼        ▼   ▼            ▼
        QueryInterceptor  Write  Event  Event SyncEngine  Connectivity
              │           Op    Buffer  Sub   (Step1+2)   Monitor
              │             │              │        │
        ┌─────┴──┐          │          ┌───┴──┐    ├──► QueueProcessor
        │        │          │          │      │    │        │
        ▼        ▼          ▼          ▼      ▼    ▼        ▼
   CacheManager  OperationQueue  RealtimeReconciler  DeltaSync
        │             │                   │               │
        ▼             ▼                   ▼               ▼
   CacheStorage  QueueStorage       CacheManager    ConflictResolver
  (SQLite/Mem)  (SQLite/Mem)         (merged)        (5 policies)
        │
   ┌────┴────┐
   │         │
   ▼         ▼
  LRU       TTL
Eviction  Eviction
```

---

## Subsystem Responsibilities

| Subsystem | Class(es) | Responsibility |
|-----------|-----------|----------------|
| **Facade** | `UltraClient`, `SupabaseUltra` | Single entry point; wires all subsystems together |
| **Query** | `UltraQueryBuilder`, `UltraFilterBuilder`, `QueryInterceptor` | Offline-aware reads and writes |
| **Cache** | `CacheManager`, `CacheEntry`, `CachePolicy`, `CacheStorage` | Transparent local data store with TTL + LRU eviction |
| **Queue** | `OperationQueue`, `QueuedOperation`, `QueueProcessor` | Persist and replay offline writes |
| **Retry** | `RetryStrategy` | Exponential backoff with jitter for queue replay |
| **Sync** | `SyncEngine`, `DeltaSync`, `SyncScheduler`, `SyncManifest` | Bidirectional sync: drain queue + fetch server deltas |
| **Conflict** | `ConflictResolver`, `VectorClock`, 5 strategy classes | Detect and resolve concurrent write conflicts |
| **Realtime** | `UltraRealtime`, `UltraChannel`, `EventBuffer`, `RealtimeReconciler` | Live change subscriptions with offline buffering |
| **Network** | `ConnectivityMonitor`, `ReachabilityChecker`, `NetworkState` | Detect and react to connectivity changes |
| **Models** | `SyncMetadata`, `LocalRecord`, `ConflictRecord`, `QueuedOperation` | Domain types shared across subsystems |
| **Exceptions** | 12 typed exception classes | Typed failure modes |

---

## Initialization Flow

```
SupabaseUltra.initialize()
    │
    ├── Supabase.initialize()               ← supabase_flutter
    │
    ├── Platform detection
    │       Mobile/Desktop → SqliteCacheAdapter + SqliteQueueStorage
    │       Web           → MemoryCacheAdapter  + InMemoryQueueStorage
    │
    ├── CacheManager.init()
    ├── OperationQueue.init()
    ├── SyncManifest.init()
    ├── ConflictResolver.init(config)
    │
    ├── ConnectivityMonitor.init()
    │       └── starts listening to connectivity_plus
    │       └── starts ReachabilityChecker periodic timer
    │
    ├── SyncEngine.init()
    │       └── subscribes to ConnectivityMonitor.onReconnect
    │           → triggers sync on reconnect
    │
    ├── SyncScheduler.start()               ← if periodicSyncInterval > 0
    │
    ├── UltraRealtime.init()
    │
    └── UltraClient constructed (wraps all above)
        SupabaseUltra._instance = UltraClient(...)
```

---

## Read Path (Online)

```
client.ultra('todos').select().eq('user_id', uid).fetch()
    │
    ▼
UltraFilterBuilder.fetch()
    │
    ▼
QueryInterceptor.intercept(cacheKey, policy, networkFetcher)
    │
    ├── CachePolicy.strategy == networkFirst?
    │       Try network first
    │           └─ success → cache.set(key, data) → return data
    │           └─ failure → cache.get(key)?.data (stale fallback)
    │
    ├── CachePolicy.strategy == cacheFirst?
    │       cache.get(key)
    │           └─ hit + not expired → return cached data
    │           └─ miss or expired  → network → cache.set() → return
    │
    ├── CachePolicy.strategy == staleWhileRevalidate?
    │       cache.get(key) → return immediately (stale ok)
    │       Trigger background network fetch → cache.set() (async)
    │
    └── CachePolicy.strategy == noCache?
            network directly → return
```

---

## Write Path (Offline)

```
client.ultra('todos').insert({'title': 'Test'})
    │
    ▼
UltraQueryBuilder.insert()
    │
    ├── ConnectivityMonitor.isOnline?
    │       YES → Supabase.from('todos').insert(data) → return UltraWriteResult(isSuccess: true)
    │       NO  ↓
    │
    ├── OperationQueue.enqueueInsert('todos', data)
    │       → persist QueuedOperation to SQLite
    │       → assign UUID, set createdAt
    │
    ├── CacheManager.applyOptimisticUpdate()
    │       → update in-memory cache immediately
    │       → UI sees the change instantly
    │
    └── return UltraWriteResult(isQueued: true, queuedOperationId: uuid)
```

---

## Sync Path

```
SyncEngine.sync()   [triggered by: reconnect | schedule | forceSync()]
    │
    ├── emit SyncState(status: syncing)
    │
    ├── Step 1: QueueProcessor.drainQueue()
    │       readyOperations() → sort by createdAt (FIFO)
    │       For each QueuedOperation:
    │           replay to Supabase (insert/update/delete/upsert)
    │           success  → markCompleted() → remove from queue
    │           failure  → markFailed() → nextRetryAt = RetryStrategy.nextRetryAt(attempt)
    │           retries exhausted → deadLetter()
    │
    ├── Step 2: DeltaSync.sync(tables)
    │       For each table in config:
    │           lastSync = SyncManifest.lastSyncAt(table)  [null on first run]
    │           query Supabase: WHERE updated_at > lastSync LIMIT 1000
    │           For each server row:
    │               check local cache for same record
    │               hadConflict = localVersion exists AND differs
    │               winner = ConflictResolver.resolve(local, server, policy)
    │           CacheManager.invalidateTable(table)
    │           SyncManifest.recordSync(table, syncedAt: now)
    │
    ├── emit SyncState(status: success, lastResult: SyncResult(...))
    │
    └── SyncScheduler schedules next tick (after periodicSyncInterval)
```

---

## Realtime Path

```
Supabase WebSocket event arrives (INSERT/UPDATE/DELETE)
    │
    ▼
UltraRealtime intercepts
    │
    ├── isOnline?
    │       YES → deliver to UltraChannelSubscription handlers immediately
    │       NO  → EventBuffer.add(BufferedRealtimeEvent(...))
    │                 (evict if > maxEvents or > maxAge)
    │
On reconnect (ConnectivityMonitor.onReconnect):
    │
    ▼
EventBuffer.drainAll()
    │
    ▼
RealtimeReconciler.reconcile(events)
    │ For each event (oldest → newest):
    │   INSERT → cacheManager.applyOptimisticUpdate(..., 'insert')
    │   UPDATE → cacheManager.applyOptimisticUpdate(..., 'update')
    │   DELETE → cacheManager.applyOptimisticUpdate(..., 'delete')
    │
    ▼
Cache updated → StreamBuilders rebuild → UI refreshed
```

---

## Design Decisions

### 1. Singleton Initializer Pattern

`SupabaseUltra` uses a singleton because `supabase_flutter` itself is a singleton (`Supabase.instance`). This keeps initialization patterns consistent and avoids multiple conflicting database connections.

**Trade-off:** Makes dependency injection harder. For testability, inject `UltraClient` via constructor rather than accessing `SupabaseUltra.instance` directly in your widgets.

---

### 2. Cache-Aside Pattern

Ultra uses a cache-aside approach: the application is responsible for populating the cache through reads (not a write-through cache). This keeps the cache coherent with actual Supabase responses and avoids stale data propagation.

**Exception:** Optimistic writes do update the cache immediately to give instant UI feedback.

---

### 3. Delta Sync over Full Sync

Full table downloads are expensive on mobile (bandwidth, battery). By tracking `updated_at` timestamps in a `SyncManifest`, Ultra fetches only the rows that changed. This scales to tables with millions of rows without impacting app startup time.

**Requirement:** Your tables must have an `updated_at` column with an auto-update trigger. Without it, Ultra falls back to full sync (up to 5000 rows).

---

### 4. Optimistic Updates

Writes are applied to the local cache immediately, before Supabase confirms them. This gives the user instant feedback and makes the app feel fast even on slow networks.

**Consistency:** If a write fails (queue operation dead-lettered), the optimistic update is reverted and the cache is invalidated, forcing a fresh fetch.

---

### 5. Five Conflict Strategies

Rather than imposing one conflict resolution approach, Ultra provides five strategies to match different app semantics:
- Admin data → `serverWins`
- User-owned data → `clientWins`
- Collaborative editing → `lastWriteWins` or `fieldLevelMerge`
- Complex business rules → `custom`

---

### 6. Two-Level Network Detection

`connectivity_plus` detects OS-level network interfaces (Wi-Fi, cellular). But a device can have an active interface while the Supabase endpoint is unreachable (project paused, DNS failure). `ReachabilityChecker` adds a second layer — an actual HTTP HEAD probe — to differentiate `online` from `reachabilityFailed`.

---

### 7. Platform-Adaptive Storage

On mobile/desktop, SQLite provides crash-safe persistence for both the cache and the write queue. On web, in-memory adapters are used (IndexedDB support is planned). The storage layer is abstracted via `CacheStorage` interface, allowing custom adapters.

---

## Dependency Graph

```
supabase_flutter_ultra
    ├── supabase_flutter ^2.8.0   (Supabase client + realtime)
    ├── drift ^2.18.0             (SQLite ORM — optional, for advanced adapters)
    ├── sqflite ^2.3.3+1          (SQLite — cache + queue on mobile/desktop)
    ├── connectivity_plus ^6.0.3  (OS network state)
    ├── rxdart ^0.28.0            (stream utilities for realtime)
    ├── uuid ^4.4.0               (UUID generation for queue operations)
    ├── logging ^1.2.0            (structured logging)
    ├── path_provider ^2.1.3      (SQLite database paths)
    └── meta ^1.12.0              (@immutable, @visibleForTesting)
```

---

## File Structure

```
lib/
├── supabase_flutter_ultra.dart     ← Barrel export (public API)
└── src/
    ├── cache/
    │   ├── adapters/
    │   │   ├── memory_cache_adapter.dart
    │   │   └── sqlite_cache_adapter.dart
    │   ├── eviction/
    │   │   ├── lru_eviction.dart
    │   │   └── ttl_eviction.dart
    │   ├── cache_entry.dart
    │   ├── cache_manager.dart
    │   ├── cache_policy.dart
    │   └── cache_storage.dart
    ├── conflict/
    │   ├── strategies/
    │   │   ├── client_wins_strategy.dart
    │   │   ├── custom_merge_strategy.dart
    │   │   ├── field_level_merge_strategy.dart
    │   │   ├── last_write_wins_strategy.dart
    │   │   └── server_wins_strategy.dart
    │   ├── conflict_policy.dart
    │   ├── conflict_resolver.dart
    │   └── vector_clock.dart
    ├── core/
    │   ├── ultra_client.dart
    │   ├── ultra_config.dart
    │   ├── ultra_exceptions.dart
    │   └── ultra_initializer.dart
    ├── models/
    │   ├── conflict_record.dart
    │   ├── local_record.dart
    │   └── sync_metadata.dart
    ├── network/
    │   ├── connectivity_monitor.dart
    │   ├── network_state.dart
    │   └── reachability_checker.dart
    ├── query/
    │   ├── query_interceptor.dart
    │   ├── ultra_filter_builder.dart
    │   └── ultra_query_builder.dart
    ├── queue/
    │   ├── operation_queue.dart
    │   ├── operation_type.dart
    │   ├── queue_persistence.dart
    │   ├── queue_processor.dart
    │   ├── queued_operation.dart
    │   └── retry_strategy.dart
    ├── realtime/
    │   ├── event_buffer.dart
    │   ├── realtime_reconciler.dart
    │   └── ultra_realtime.dart
    ├── sync/
    │   ├── delta_sync.dart
    │   ├── sync_engine.dart
    │   ├── sync_manifest.dart
    │   ├── sync_scheduler.dart
    │   └── sync_state.dart
    └── utils/
        ├── id_generator.dart
        ├── serialization_helper.dart
        └── timestamp_utils.dart
```
