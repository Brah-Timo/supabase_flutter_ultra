# Exceptions

`supabase_flutter_ultra` defines a typed exception hierarchy so you can catch and handle specific failure modes cleanly.

---

## Hierarchy

```
UltraException (base)
├── CacheException
│   └── CacheExpiredException
├── QueueFullException
├── QueueOperationFailedException
├── SyncException
│   └── SchemaMismatchException
├── ConflictResolutionException
├── OfflineModeException
│   └── EndpointUnreachableException
├── NotInitializedException
└── AlreadyInitializedException
```

All exceptions extend `UltraException` which extends `Exception`.

---

## Base Class

```dart
class UltraException implements Exception {
  final String message;
  final Object? cause;      // Underlying error (if any)
  final StackTrace? trace;

  const UltraException(this.message, {this.cause, this.trace});

  @override
  String toString() => 'UltraException: $message'
      '${cause != null ? '\nCaused by: $cause' : ''}';
}
```

---

## Cache Exceptions

### `CacheException`

Thrown when the cache subsystem encounters a read or write error.

```dart
class CacheException extends UltraException {
  final String? cacheKey;
}
```

**Common causes:**
- SQLite database I/O error
- Corrupted cache entry (JSON decode failure)
- Disk full

**Catch pattern:**

```dart
try {
  final data = await client.ultra('todos').select().fetch();
} on CacheException catch (e) {
  print('Cache error for key ${e.cacheKey}: ${e.message}');
  // Fall back to direct Supabase call
  final data = await client.raw.from('todos').select().execute();
}
```

---

### `CacheExpiredException`

A subclass of `CacheException`. Thrown when `CacheStrategy.offlineOnly` is used and the only available cache entry has passed its TTL.

```dart
class CacheExpiredException extends CacheException {
  final DateTime expiredAt;
}
```

**Catch pattern:**

```dart
try {
  final data = await client.ultra('todos').select().fetch();
} on CacheExpiredException catch (e) {
  print('Cache expired at ${e.expiredAt} — no fresh data available offline');
  showError('Data is outdated. Please connect to refresh.');
}
```

---

## Queue Exceptions

### `QueueFullException`

Thrown when an offline write is attempted but the queue has reached `UltraConfig.maxQueueSize`.

```dart
class QueueFullException extends UltraException {
  final int maxSize;
  final int currentSize;
}
```

**Catch pattern:**

```dart
try {
  await client.ultra('logs').insert({'event': 'click', 'ts': now});
} on QueueFullException catch (e) {
  print('Queue full (${e.currentSize}/${e.maxSize}) — cannot queue more writes');
  // Increase maxQueueSize or implement queue draining logic
}
```

**Prevention:** Increase `maxQueueSize` or implement a write-batching strategy to reduce queue pressure.

---

### `QueueOperationFailedException`

Thrown when a specific queued operation fails after all retry attempts (dead-lettered).

```dart
class QueueOperationFailedException extends UltraException {
  final String operationId;
  final String table;
  final int attemptCount;
}
```

**Catch pattern:**

```dart
try {
  await client.forceSync();
} on QueueOperationFailedException catch (e) {
  print(
    'Operation ${e.operationId} on ${e.table} '
    'failed after ${e.attemptCount} attempts: ${e.message}',
  );
  // Show user: one of their offline writes could not be saved
}
```

---

## Sync Exceptions

### `SyncException`

Thrown when a sync cycle fails — either during queue drain or delta sync.

```dart
class SyncException extends UltraException {
  final String? table; // null = general sync failure
}
```

**Catch pattern:**

```dart
try {
  await client.forceSync();
} on SyncException catch (e) {
  if (e.table != null) {
    print('Sync failed for table "${e.table}": ${e.message}');
  } else {
    print('General sync failure: ${e.message}');
  }
}
```

---

### `SchemaMismatchException`

A subclass of `SyncException`. Thrown when the Supabase table schema does not match what Ultra expects (e.g. missing `_sync_at` column).

```dart
class SchemaMismatchException extends SyncException {
  final String expectedColumn;
}
```

**Catch pattern:**

```dart
try {
  await client.forceSync();
} on SchemaMismatchException catch (e) {
  print(
    'Schema mismatch on table "${e.table}": '
    'missing column "${e.expectedColumn}"'
  );
  // Run the SQL setup (see doc/13-sql-setup.md)
}
```

---

## Conflict Exceptions

### `ConflictResolutionException`

Thrown when conflict resolution fails — for example, when `ConflictPolicy.custom` is set but no `customConflictHandler` is provided.

```dart
class ConflictResolutionException extends UltraException {
  final String table;
  final dynamic recordId;
  final ConflictPolicy policy;
}
```

**Catch pattern:**

```dart
try {
  await client.forceSync();
} on ConflictResolutionException catch (e) {
  print(
    'Conflict resolution failed for record ${e.recordId} '
    'in "${e.table}" using policy ${e.policy}: ${e.message}'
  );
}
```

---

## Offline / Network Exceptions

### `OfflineModeException`

Thrown when a write is attempted with no `CachePolicy` that supports queuing, and the device is offline.

```dart
class OfflineModeException extends UltraException {
  final String table;
}
```

**Catch pattern:**

```dart
try {
  await client.ultra('messages').insert({'text': 'Hello'});
} on OfflineModeException catch (e) {
  print('Cannot write to "${e.table}" while offline');
}
```

---

### `EndpointUnreachableException`

A subclass of `OfflineModeException`. Thrown when the device has network connectivity but the Supabase endpoint is not reachable (DNS failure, project paused, firewall).

```dart
class EndpointUnreachableException extends OfflineModeException {
  final String supabaseUrl;
}
```

**Catch pattern:**

```dart
try {
  await client.forceSync();
} on EndpointUnreachableException catch (e) {
  print('Supabase unreachable at ${e.supabaseUrl}');
  // Check project status, verify URL, check network
}
```

---

## Initialization Exceptions

### `NotInitializedException`

Thrown when you access `SupabaseUltra.instance` before calling `SupabaseUltra.initialize()`.

```dart
class NotInitializedException extends UltraException {}
```

**Catch pattern:**

```dart
try {
  final client = SupabaseUltra.instance.client;
} on NotInitializedException {
  // Initialize first
  await SupabaseUltra.initialize(...);
}
```

**Prevention:** Always call `await SupabaseUltra.initialize(...)` in `main()` before `runApp()`.

---

### `AlreadyInitializedException`

Thrown when `SupabaseUltra.initialize()` is called a second time without an intervening `reset()`.

```dart
class AlreadyInitializedException extends UltraException {}
```

**Catch pattern:**

```dart
// In tests — reset before each re-initialization
await SupabaseUltra.reset();
await SupabaseUltra.initialize(...);
```

---

## Complete Exception Handler

```dart
Future<void> safeSync() async {
  try {
    await SupabaseUltra.instance.client.forceSync();
  } on NotInitializedException {
    // Bug: initialize() not called
    await SupabaseUltra.initialize(
      supabaseUrl: Env.supabaseUrl,
      supabaseAnonKey: Env.anonKey,
    );
  } on EndpointUnreachableException catch (e) {
    logWarning('Supabase unreachable: ${e.supabaseUrl}');
  } on SchemaMismatchException catch (e) {
    logError('Schema mismatch on ${e.table}: column ${e.expectedColumn} missing');
    showAlert('Database setup required — contact support');
  } on QueueOperationFailedException catch (e) {
    logError('Dead-lettered operation ${e.operationId}');
    showAlert('Some offline changes could not be saved');
  } on SyncException catch (e) {
    logWarning('Sync error: ${e.message}');
  } on UltraException catch (e) {
    logError('Ultra error: ${e.message}', e.cause);
  } catch (e, st) {
    logError('Unexpected error during sync', e, st);
  }
}
```

---

## Exception Map

| Exception | When Thrown | Recovery |
|-----------|-------------|----------|
| `CacheException` | I/O error reading/writing cache | Retry; fall back to raw Supabase |
| `CacheExpiredException` | `offlineOnly` strategy, cache TTL elapsed | Connect to internet |
| `QueueFullException` | Queue at max capacity | Increase `maxQueueSize`; drain queue |
| `QueueOperationFailedException` | Operation dead-lettered | Inspect and re-queue manually |
| `SyncException` | Sync cycle error | Retry `forceSync()`; check logs |
| `SchemaMismatchException` | Missing `_sync_at` etc. | Run SQL setup |
| `ConflictResolutionException` | Custom policy, no handler | Provide `customConflictHandler` |
| `OfflineModeException` | Write with no queue support, offline | Enable queue or wait for connectivity |
| `EndpointUnreachableException` | Network up, Supabase down | Check project status |
| `NotInitializedException` | `instance` accessed before `initialize()` | Call `initialize()` first |
| `AlreadyInitializedException` | `initialize()` called twice | Call `reset()` between initializations |
