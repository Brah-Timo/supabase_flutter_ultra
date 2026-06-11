# Cache System

`supabase_flutter_ultra` ships a layered caching system that intercepts reads, stores results locally, and serves them offline — without changing your query code.

---

## Overview

```
UltraFilterBuilder.fetch()
        │
        ▼
  QueryInterceptor
        │
  ┌─────┴──────┐
  │ CachePolicy│ ─── networkFirst / cacheFirst / staleWhileRevalidate / offlineOnly / noCache
  └─────┬──────┘
        │
        ▼
  CacheManager
        │
  ┌─────┴──────┐
  │CacheStorage│ ─── SqliteCacheAdapter (mobile/desktop)
  └─────┬──────┘     MemoryCacheAdapter (web / tests)
        │
        ▼
  LruEviction + TtlEviction (housekeeping)
```

---

## CachePolicy

`CachePolicy` describes the behaviour of every query for a given table. It bundles a `CacheStrategy` with TTL, size limits, and offline behaviour.

```dart
class CachePolicy {
  final CacheStrategy strategy;
  final Duration ttl;
  final int maxEntries;
  final bool serveStaleOnError;
}
```

### Built-in Presets

| Preset | Strategy | TTL | Max Entries | Stale on Error |
|--------|----------|-----|-------------|----------------|
| `CachePolicy.aggressive` | `networkFirst` | 1 hour | 1000 | `true` |
| `CachePolicy.conservative` | `cacheFirst` | 5 minutes | 500 | `true` |
| `CachePolicy.staleWhileRevalidate` | `staleWhileRevalidate` | 10 minutes | 500 | `true` |
| `CachePolicy.offlineOnly` | `offlineOnly` | 24 hours | 2000 | `true` |
| `CachePolicy.noCache` | `noCache` | — | — | `false` |

### Custom Policy

```dart
const myPolicy = CachePolicy(
  strategy: CacheStrategy.cacheFirst,
  ttl: const Duration(hours: 2),
  maxEntries: 300,
  serveStaleOnError: true,
);

// Use globally
UltraConfig(defaultCachePolicy: myPolicy)

// Use per-table
TableSyncConfig(cachePolicy: myPolicy)
```

---

## Cache Strategies

### `networkFirst`

Always tries the network first. If the network request succeeds, the result is cached and returned. If the network fails and there is a valid (non-expired) cache entry, it is returned as a fallback.

**Best for:** Data that changes frequently and must be fresh when online.

```
Request → Network → Cache result → Return network data
              ↓ (if network fails)
         → Cache read → Return stale data (if serveStaleOnError)
```

### `cacheFirst`

Reads from cache first. Only goes to the network if the cache is missing or expired.

**Best for:** Relatively static data (user profiles, lookup tables). Reduces Supabase read load.

```
Request → Cache read → Hit + not expired → Return cached data
                     → Miss or expired   → Network → Cache result → Return
```

### `staleWhileRevalidate`

Returns cached data immediately (even if stale), then revalidates in the background. The UI gets instant data; a subsequent rebuild may show fresh data.

**Best for:** High-frequency reads where latency matters more than absolute freshness.

```
Request → Cache read → Return (stale OK)
                     → Trigger background network fetch → Update cache
```

### `offlineOnly`

Never goes to the network — reads only from cache. All writes are queued.

**Best for:** Fully offline scenarios, or tables managed entirely by the sync engine.

```
Request → Cache read → Return or throw CacheException (no data)
```

### `noCache`

Never reads from or writes to cache. Every query goes directly to Supabase.

**Best for:** Real-time-sensitive data (e.g. live chat messages) where caching would be misleading.

```
Request → Network → Return (no cache interaction)
```

---

## CacheManager

`CacheManager` is the internal orchestrator. You rarely call it directly — the query builder handles cache interaction automatically. However, `UltraClient` exposes the key management methods.

### API Summary

```dart
// Build a canonical cache key for a query
String buildCacheKey(
  String table, {
  Map<String, dynamic>? filters,
  String? select,
  int? limit,
  String? orderBy,
});

// Read a cache entry (returns null if missing or expired)
Future<CacheEntry?> get(String key);

// Write a cache entry
Future<void> set(String key, List<Map<String, dynamic>> data, CachePolicy policy);

// Optimistic updates (applied immediately, before network confirmation)
Future<void> applyOptimisticUpdate({
  required String table,
  required String primaryKey,
  required dynamic id,
  required Map<String, dynamic> updates,
  required String operationType, // 'insert' | 'update' | 'delete'
});

// Revert a previously applied optimistic update
Future<void> revertOptimisticUpdate(String operationId);

// Invalidate all entries for a table
Future<void> invalidateTable(String table);

// Invalidate a specific cache key
Future<void> invalidateKey(String key);

// Clear everything
Future<void> clearAll();

// Entry count across all tables
Future<int> get entryCount;

// Cleanup
Future<void> dispose();
```

### Cache Key Format

Cache keys are deterministic strings built from query parameters:

```
todos:user_id=abc123:is_done=false:select=id,title:limit=50:orderBy=created_at.desc
```

Same query parameters → same key → cache hit.

---

## CacheEntry

Every cached result is stored as an immutable `CacheEntry`:

```dart
class CacheEntry {
  final String key;
  final List<Map<String, dynamic>> data; // The rows
  final DateTime cachedAt;
  final DateTime expiresAt;
  final String? etag; // Server ETag for conditional requests

  bool get isExpired => DateTime.now().isAfter(expiresAt);
  Duration get age => DateTime.now().difference(cachedAt);
}
```

---

## Cache Adapters

### SqliteCacheAdapter (Mobile / Desktop)

Default adapter on all non-web platforms. Persists data across app restarts.

**Schema:**

```sql
CREATE TABLE cache_entries (
  key         TEXT PRIMARY KEY,
  data        TEXT NOT NULL,        -- JSON-encoded rows
  cached_at   TEXT NOT NULL,        -- ISO-8601 UTC
  expires_at  TEXT NOT NULL,        -- ISO-8601 UTC
  etag        TEXT,
  accessed_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_expires  ON cache_entries(expires_at);
CREATE INDEX idx_accessed ON cache_entries(accessed_at); -- for LRU queries
```

**Key features:**
- `accessed_at` is updated on every read for LRU tracking
- `sweepExpired()` removes all rows past `expires_at`
- `lruKeys(n)` returns the N least-recently-accessed keys

### MemoryCacheAdapter (Web / Tests)

In-memory adapter — no persistence. Automatically selected on web and in test environments. Ideal for unit tests (no database setup needed).

---

## Eviction

### LRU Eviction

Tracks access order in a `LinkedHashMap<String, DateTime>`. When the cache exceeds `maxEntries`, the oldest-accessed entries are evicted first.

```dart
final lru = LruEviction();
lru.recordAccess('todos:user=abc');  // mark accessed
lru.recordAccess('posts:limit=20'); // more recently accessed

final toDelete = lru.evict(1);
// → ['todos:user=abc'] (least recently accessed)
```

### TTL Eviction

Entries are given an `expiresAt` timestamp at write time based on `CachePolicy.ttl`. On every cache read, expired entries are ignored even if present. The `SqliteCacheAdapter.sweepExpired()` method purges them from storage during periodic housekeeping.

---

## Optimistic Updates

When a write is made (online or offline), Ultra can immediately update the local cache so the UI reflects the change before the server confirms it.

```dart
// Insert optimistic update
await cacheManager.applyOptimisticUpdate(
  table: 'todos',
  primaryKey: 'id',
  id: newId,
  updates: {'id': newId, 'title': 'New item', 'is_done': false},
  operationType: 'insert',
);

// If the network write fails:
await cacheManager.revertOptimisticUpdate(operationId);
```

The query builder applies these automatically when you call `.insert()`, `.update()`, or `.delete()`.

---

## Cache Invalidation Patterns

```dart
final client = SupabaseUltra.instance.client;

// Invalidate a whole table (e.g. after a large batch import)
await client.invalidateTable('todos');

// Clear all caches (e.g. on sign-out)
await client.clearCache();

// Targeted: build the key and invalidate
// (advanced usage — prefer invalidateTable for simplicity)
final key = cacheManager.buildCacheKey(
  'todos',
  filters: {'user_id:=': userId},
  limit: 50,
);
await cacheManager.invalidateKey(key);
```

---

## Cache and Realtime Together

When a realtime event arrives for a subscribed table, Ultra automatically applies the change to the local cache via `CacheManager.applyOptimisticUpdate()`. This means `StreamBuilder` widgets rebuilding on cache changes see real-time updates without a full re-fetch.

See [Realtime](08-realtime.md) for how events flow into the cache.
