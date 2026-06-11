# UltraClient — API Reference

`UltraClient` is the central facade for all offline-first operations. You obtain it via:

```dart
final client = SupabaseUltra.instance.client;
```

---

## Class Definition

```dart
class UltraClient {
  // Raw Supabase client (for operations outside Ultra's scope)
  final SupabaseClient raw;

  // Supabase auth shortcuts
  GoTrueClient get auth;

  // Entry point for table operations
  UltraQueryBuilder ultra(String table);

  // Sync state stream
  Stream<SyncState> get syncStateStream;

  // Trigger a full sync manually
  Future<void> forceSync();

  // Number of queued offline writes waiting to sync
  Future<int> get pendingOperationsCount;

  // Cache management
  Future<void> clearCache();
  Future<void> invalidateTable(String table);

  // Realtime
  UltraRealtime get realtime;

  // Network monitoring
  Stream<NetworkState> get networkStateStream;
  bool get isOnline;

  // Current config
  UltraConfig get config;

  // Cleanup
  Future<void> dispose();
}
```

---

## Properties

### `raw` → `SupabaseClient`

Provides direct access to the underlying `supabase_flutter` client for operations that fall outside Ultra's scope (auth, storage, RPC functions, etc.).

```dart
// Auth
final user = client.raw.auth.currentUser;

// Storage
await client.raw.storage.from('avatars').upload('path', bytes);

// RPC
final result = await client.raw.rpc('my_function', params: {'arg': 1});
```

### `auth` → `GoTrueClient`

Convenience shortcut to `raw.auth`.

```dart
await client.auth.signInWithPassword(email: email, password: password);
final user = client.auth.currentUser;
await client.auth.signOut();
```

### `isOnline` → `bool`

Synchronous snapshot of the current network state.

```dart
if (!client.isOnline) {
  showOfflineBanner();
}
```

### `config` → `UltraConfig`

Read-only access to the configuration that was passed at initialization.

```dart
print(client.config.maxQueueSize);
```

---

## Methods

### `ultra(String table)` → `UltraQueryBuilder`

Creates a query builder scoped to the given Supabase table.

```dart
final builder = client.ultra('todos');
```

From the builder you can chain reads (`.select()`, `.eq()`, `.fetch()`) and writes (`.insert()`, `.update()`, `.delete()`, `.upsert()`). See [Query Builder](10-query-builder.md) for the full API.

```dart
// Read
final rows = await client.ultra('todos')
    .select('id, title, is_done')
    .eq('user_id', uid)
    .order('created_at', ascending: false)
    .limit(20)
    .fetch();

// Write
await client.ultra('todos').insert({'title': 'Hello', 'user_id': uid});
await client.ultra('todos').update({'is_done': true}, eq: {'id': id});
await client.ultra('todos').delete(eq: {'id': id});
await client.ultra('todos').upsert({'id': id, 'title': 'New title'});
```

---

### `forceSync()` → `Future<void>`

Triggers an immediate full sync cycle:

1. Drains the offline queue (replays pending writes to Supabase)
2. Runs delta sync for all configured tables (fetches server changes)

```dart
// E.g. triggered by a pull-to-refresh gesture
await client.forceSync();
```

Throws a `SyncException` if the sync fails. The `syncStateStream` emits progress updates.

---

### `pendingOperationsCount` → `Future<int>`

Returns the number of write operations sitting in the offline queue, waiting to be synced.

```dart
final count = await client.pendingOperationsCount;
if (count > 0) {
  print('$count operations pending sync');
}
```

---

### `clearCache()` → `Future<void>`

Removes **all** cached entries from the local store. The next read for any table will fetch from the network.

```dart
// E.g. on sign-out
await client.clearCache();
```

---

### `invalidateTable(String table)` → `Future<void>`

Removes all cache entries for a specific table only. Useful to force a fresh fetch for one table without affecting the rest.

```dart
await client.invalidateTable('todos');
// Next fetch for 'todos' will go to the network
```

---

### `dispose()` → `Future<void>`

Shuts down all internal subsystems (sync scheduler, connectivity monitor, realtime channels, cache storage). Call this in tests and when you `reset()` the singleton.

```dart
await SupabaseUltra.instance.dispose();
```

---

## Streams

### `syncStateStream` → `Stream<SyncState>`

Emits a `SyncState` snapshot on every sync event. Use this to show loading indicators and report sync errors.

```dart
client.syncStateStream.listen((state) {
  switch (state.status) {
    case SyncStatus.idle:       print('Idle');
    case SyncStatus.syncing:    print('Syncing…');
    case SyncStatus.success:    print('Synced at ${state.lastSuccessAt}');
    case SyncStatus.failed:     print('Error: ${state.lastError}');
    case SyncStatus.offline:    print('Offline');
    case SyncStatus.queuing:    print('Queueing writes');
  }
});
```

See [Sync Engine — SyncState](06-sync-engine.md#syncstate) for all fields.

### `networkStateStream` → `Stream<NetworkState>`

Emits `NetworkState` values whenever connectivity changes.

```dart
client.networkStateStream.listen((state) {
  switch (state) {
    case NetworkState.online:             print('Fully online');
    case NetworkState.offline:            print('Offline');
    case NetworkState.reachabilityFailed: print('Network up but Supabase unreachable');
    case NetworkState.weak:               print('Weak connection');
  }
});
```

---

## Realtime

### `realtime` → `UltraRealtime`

Access the realtime subsystem to subscribe to table changes. See [Realtime](08-realtime.md).

```dart
final sub = client.realtime
    .channel('todos')
    .onAll((event) {
      print('Event: ${event.eventType} on todos');
    })
    .listen();

// Later...
await sub.cancel();
```

---

## Complete Example

```dart
class TodoRepository {
  final UltraClient _client = SupabaseUltra.instance.client;
  late final StreamSubscription<SyncState> _syncSub;

  void init() {
    _syncSub = _client.syncStateStream.listen((state) {
      if (state.status == SyncStatus.failed) {
        _handleSyncError(state.lastError);
      }
    });
  }

  Future<List<Map<String, dynamic>>> fetchTodos(String userId) {
    return _client
        .ultra('todos')
        .select('id, title, is_done, created_at')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .fetch();
  }

  Future<void> addTodo(String title, String userId) async {
    await _client.ultra('todos').insert({
      'title': title,
      'user_id': userId,
      'is_done': false,
    });
  }

  Future<void> completeTodo(String id) async {
    await _client.ultra('todos').update({'is_done': true}, eq: {'id': id});
  }

  Future<void> deleteTodo(String id) async {
    await _client.ultra('todos').delete(eq: {'id': id});
  }

  Future<void> refresh() => _client.forceSync();

  void dispose() {
    _syncSub.cancel();
  }

  void _handleSyncError(Object? error) {
    // log / show snackbar
  }
}
```
