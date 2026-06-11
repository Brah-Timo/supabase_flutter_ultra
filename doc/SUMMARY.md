# supabase_flutter_ultra — Documentation

**Version:** 0.1.0  
**Package:** `supabase_flutter_ultra`

> Offline-first Flutter/Dart wrapper for `supabase_flutter` with intelligent caching, offline write queuing, delta sync, conflict resolution, and buffered realtime.

---

## Table of Contents

| # | Document | Description |
|---|----------|-------------|
| — | **[SUMMARY.md](SUMMARY.md)** | This index |
| 01 | **[Getting Started](01-getting-started.md)** | Installation, initialization, quick start guide |
| 02 | **[UltraClient](02-ultra-client.md)** | Central facade — full public API reference |
| 03 | **[Configuration](03-configuration.md)** | `UltraConfig` + `TableSyncConfig` — all parameters |
| 04 | **[Cache System](04-cache.md)** | `CacheManager`, `CachePolicy`, strategies, adapters, eviction |
| 05 | **[Offline Queue](05-offline-queue.md)** | `OperationQueue`, `QueueProcessor`, `RetryStrategy`, persistence |
| 06 | **[Sync Engine](06-sync-engine.md)** | `SyncEngine`, `DeltaSync`, `SyncScheduler`, sync lifecycle |
| 07 | **[Conflict Resolution](07-conflict-resolution.md)** | All 5 conflict strategies with examples |
| 08 | **[Realtime](08-realtime.md)** | `UltraRealtime`, `UltraChannel`, offline buffering, reconnect replay |
| 09 | **[Network Monitor](09-network.md)** | `ConnectivityMonitor`, `NetworkState`, `ReachabilityChecker` |
| 10 | **[Query Builder](10-query-builder.md)** | `UltraQueryBuilder`, `UltraFilterBuilder`, `UltraWriteResult` |
| 11 | **[Exceptions](11-exceptions.md)** | Full exception hierarchy with catch patterns |
| 12 | **[Models](12-models.md)** | `SyncMetadata`, `LocalRecord`, `ConflictRecord`, `QueuedOperation` |
| 13 | **[SQL Setup](13-sql-setup.md)** | Supabase SQL schema for delta sync support |
| 14 | **[Testing](14-testing.md)** | Test helpers, mocking strategies, integration test patterns |
| 15 | **[Architecture](15-architecture.md)** | Architecture diagrams, design decisions, data flow |

---

## Quick Navigation

### Core APIs
- [`SupabaseUltra.initialize()`](01-getting-started.md#initialization) — bootstrap the package
- [`UltraClient`](02-ultra-client.md) — the main entry point for all operations
- [`UltraQueryBuilder`](10-query-builder.md) — read/write with offline support

### Offline & Sync
- [Cache Strategies](04-cache.md#cache-strategies) — `networkFirst`, `cacheFirst`, `staleWhileRevalidate`, `offlineOnly`, `noCache`
- [Write Queue](05-offline-queue.md) — automatic queuing of writes when offline
- [Delta Sync](06-sync-engine.md#delta-sync) — only sync changed rows using `updated_at` filters
- [Conflict Resolution](07-conflict-resolution.md) — `serverWins`, `clientWins`, `lastWriteWins`, `fieldLevelMerge`, `custom`

### Realtime
- [UltraChannel](08-realtime.md#ultrachannel) — subscribe to table changes
- [Offline Buffering](08-realtime.md#offline-buffering) — events buffered while offline, replayed on reconnect

### Error Handling
- [Exception Hierarchy](11-exceptions.md) — typed exceptions for every failure mode

---

## Subsystem Overview

```
┌──────────────────────────────────────────────────────┐
│                   Your Flutter App                    │
└───────────────────────┬──────────────────────────────┘
                        │ ultra(table).select().eq(...).fetch()
                        ▼
┌──────────────────────────────────────────────────────┐
│                    UltraClient                        │
│   (SupabaseUltra.instance.client)                    │
└──┬──────────────┬────────────────┬───────────────────┘
   │              │                │
   ▼              ▼                ▼
CacheManager  OperationQueue  SyncEngine
   │              │                │
   ▼              ▼                ▼
CacheStorage  QueueStorage    DeltaSync + ConflictResolver
(SQLite/Mem)  (SQLite/Mem)
```

See [Architecture](15-architecture.md) for the full diagram and data flow descriptions.

---

## Package at a Glance

```yaml
# pubspec.yaml
dependencies:
  supabase_flutter_ultra: ^0.1.0
```

```dart
// main.dart
await SupabaseUltra.initialize(
  supabaseUrl: 'https://your-project.supabase.co',
  supabaseAnonKey: 'your-anon-key',
  config: UltraConfig(
    defaultCachePolicy: CachePolicy.conservative,
    periodicSyncInterval: const Duration(minutes: 5),
  ),
);

final client = SupabaseUltra.instance.client;

// Read with cache
final todos = await client.ultra('todos').select().fetch();

// Write (queued if offline)
await client.ultra('todos').insert({'title': 'Buy milk'});
```
