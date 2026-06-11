# Offline Queue

When the device is offline, `supabase_flutter_ultra` transparently queues write operations (insert, update, delete, upsert) in a persistent local store. Once connectivity returns, the queue is drained in order — with automatic retries on failure.

---

## How It Works

```
User calls client.ultra('todos').insert({...})
           │
           ▼
   ConnectivityMonitor.isOnline?
           │
    ┌──────┴──────┐
    │ YES (online) │          │ NO (offline)
    ▼              ▼          ▼
Direct Supabase    ──────►  OperationQueue.enqueueInsert()
write succeeds               (persisted to SQLite / memory)
                                       │
                             Later, on reconnect:
                                       │
                             QueueProcessor.drainQueue()
                                       │
                             For each QueuedOperation:
                               → Replay to Supabase
                               → On success: markCompleted()
                               → On failure: markFailed() → schedule retry
                               → Max retries exceeded: deadLetter()
```

---

## OperationQueue

The `OperationQueue` manages the FIFO queue of pending write operations.

### API Reference

```dart
class OperationQueue {
  // Initialize storage (called internally during SupabaseUltra.initialize)
  Future<void> init();

  // Enqueue operations (called automatically by UltraQueryBuilder)
  Future<QueuedOperation> enqueueInsert(String table, Map<String, dynamic> data, {String primaryKey = 'id'});
  Future<QueuedOperation> enqueueUpdate(String table, Map<String, dynamic> data, {String primaryKey = 'id'});
  Future<QueuedOperation> enqueueDelete(String table, Map<String, dynamic> data, {String primaryKey = 'id'});
  Future<QueuedOperation> enqueueUpsert(String table, Map<String, dynamic> data, {String primaryKey = 'id'});

  // Read operations ready to process
  Future<List<QueuedOperation>> readyOperations();

  // Mark operation outcomes
  Future<void> markCompleted(String operationId);
  Future<void> markFailed(String operationId, {required DateTime nextRetryAt});
  Future<void> deadLetter(String operationId); // Move to dead-letter queue

  // Monitoring
  Stream<int> get pendingCountStream;
  Future<int> pendingCount();

  // Maintenance
  Future<void> clearAll();
}
```

### Enqueue Example (Manual)

You rarely enqueue directly — the query builder does it automatically. But if needed:

```dart
final queue = SupabaseUltra.instance.operationQueue;

await queue.enqueueInsert('todos', {
  'id': uuid(),
  'title': 'Manually queued item',
  'user_id': currentUserId,
});
```

### Monitor Pending Count

```dart
StreamBuilder<int>(
  stream: SupabaseUltra.instance.client
      .pendingOperationsCount
      .asStream()
      .asyncExpand((_) => Stream.periodic(
            const Duration(seconds: 5),
            (_) => SupabaseUltra.instance.client.pendingOperationsCount,
          ).asyncMap((f) => f)),
  builder: (context, snap) {
    final count = snap.data ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return Chip(label: Text('$count pending'));
  },
)
```

---

## QueuedOperation

Each pending write is represented as an immutable `QueuedOperation`:

```dart
class QueuedOperation {
  final String id;               // UUID v4
  final String table;            // Target table name
  final OperationType type;      // insert | update | delete | upsert
  final Map<String, dynamic> data;
  final String primaryKey;       // Usually 'id'
  final DateTime createdAt;
  final int retryCount;
  final DateTime? nextRetryAt;   // null = ready immediately
  final String? idempotencyKey;
  final String? conflictPolicyOverride;

  // Derived
  dynamic get recordId => data[primaryKey];
  bool get isReadyForRetry =>
      nextRetryAt == null || DateTime.now().isAfter(nextRetryAt!);
}
```

### OperationType

```dart
enum OperationType { insert, update, delete, upsert }
```

---

## QueueProcessor

`QueueProcessor` drains the queue when online. It is invoked by `SyncEngine.sync()` as Step 1 of every sync cycle.

**Processing order:**
1. Fetch all `readyOperations()` from the queue
2. For each operation, replay to Supabase in FIFO order
3. On success → `markCompleted()`
4. On failure → `markFailed()` + schedule next retry via `RetryStrategy`
5. If `retryCount >= maxRetryAttempts` → `deadLetter()` (operation is abandoned)

**Idempotency:** Each operation carries an optional `idempotencyKey` header sent to Supabase, preventing double-inserts if the network confirmation is lost but the write already succeeded.

---

## RetryStrategy

`RetryStrategy` determines how long to wait before each retry attempt.

### Built-in Presets

```dart
// Exponential backoff with jitter — recommended for production
RetryStrategy.defaultStrategy

// Longer delays, fewer retries — for weak/metered connections
RetryStrategy.conservative

// No retry — fail immediately and dead-letter
RetryStrategy.noRetry
```

### Strategy Types

```dart
enum RetryStrategyType {
  immediate,     // Retry right away (no delay)
  fixed,         // Fixed delay between attempts
  exponential,   // Delay doubles each attempt: initialDelay * 2^attempt
  linearBackoff, // Delay grows linearly: initialDelay * attempt
}
```

### Custom RetryStrategy

```dart
final strategy = RetryStrategy(
  type: RetryStrategyType.exponential,
  initialDelay: const Duration(seconds: 1),
  maxDelay: const Duration(minutes: 15),
  multiplier: 2.5,
  jitter: true, // adds random ±25% to prevent thundering herd
);

UltraConfig(retryStrategy: strategy)
```

### Retry Schedule Example (defaultStrategy)

| Attempt | Base Delay | With Jitter (approx.) |
|---------|-----------|----------------------|
| 1 | 1s | 0.75 – 1.25s |
| 2 | 2s | 1.5 – 2.5s |
| 3 | 4s | 3 – 5s |
| 4 | 8s | 6 – 10s |
| 5 | 16s | 12 – 20s |

---

## Queue Persistence

| Platform | Storage |
|----------|---------|
| Mobile / Desktop | SQLite via `sqflite` — survives app restarts |
| Web | In-memory — lost on page reload |

The SQLite queue table schema:

```sql
CREATE TABLE operation_queue (
  id                      TEXT PRIMARY KEY,
  table_name              TEXT NOT NULL,
  operation_type          TEXT NOT NULL,
  data                    TEXT NOT NULL,    -- JSON-encoded
  primary_key             TEXT NOT NULL DEFAULT 'id',
  created_at              TEXT NOT NULL,
  retry_count             INTEGER NOT NULL DEFAULT 0,
  next_retry_at           TEXT,
  idempotency_key         TEXT,
  conflict_policy_override TEXT,
  status                  TEXT NOT NULL DEFAULT 'pending'
                          -- 'pending' | 'failed' | 'dead_letter'
);
```

---

## Dead-Letter Queue

Operations that exceed `maxRetryAttempts` are moved to dead-letter status. They are preserved in storage (not deleted) so you can inspect and replay them manually if needed.

```dart
// Get dead-lettered operations (advanced use)
final dead = await operationQueue.readyOperations()
    ..where((op) => op.retryCount >= config.maxRetryAttempts);

// Replay manually after investigating the issue
for (final op in dead) {
  // Fix the data if needed, then re-enqueue
  await operationQueue.enqueueInsert(op.table, op.data);
}

// Or clear dead letters
await operationQueue.clearAll();
```

---

## Conflict Policy Per Operation

You can override the default conflict policy for a specific queued operation:

```dart
// Force server-wins for this particular write
await client.ultra('todos').insert(
  {'title': 'Critical insert'},
  conflictPolicyOverride: ConflictPolicy.serverWins,
);
```

The override is stored in `QueuedOperation.conflictPolicyOverride` and applied when the operation is replayed during sync.

---

## Queue and Sync Integration

The queue is drained automatically:
1. **On reconnect** — `ConnectivityMonitor.onReconnect` triggers `SyncEngine.sync()`
2. **Periodic sync** — `SyncScheduler` calls `SyncEngine.sync()` on the configured interval
3. **Manual** — `client.forceSync()`

```dart
// Monitor sync progress while queue drains
client.syncStateStream.listen((state) {
  if (state.status == SyncStatus.syncing) {
    print('Draining queue and syncing…');
  } else if (state.status == SyncStatus.success) {
    print('Queue drained! Rows synced: ${state.lastResult?.totalRowsSynced}');
  } else if (state.status == SyncStatus.failed) {
    print('Sync failed: ${state.lastError}');
  }
});
```
