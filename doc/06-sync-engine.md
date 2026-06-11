# Sync Engine

The `SyncEngine` orchestrates the full synchronization lifecycle between the local cache/queue and Supabase. It is the central coordination point that ties together the offline queue, delta sync, and conflict resolution subsystems.

---

## Sync Lifecycle

Every sync cycle runs two sequential steps:

```
SyncEngine.sync()
    │
    ├── Step 1: QueueProcessor.drainQueue()
    │       Replay all ready offline write operations to Supabase
    │       Handle failures with RetryStrategy
    │       Dead-letter operations that exceed maxRetryAttempts
    │
    └── Step 2: DeltaSync.sync(tables)
            For each configured table:
              Read SyncManifest (last sync timestamp)
              Query Supabase for rows changed since lastSyncAt
              Detect conflicts with local cache versions
              Resolve via ConflictResolver
              Invalidate cache so next read fetches fresh data
              Record new checkpoint in SyncManifest
```

---

## SyncEngine API

```dart
class SyncEngine {
  // Perform a full sync cycle (queue drain + delta sync)
  Future<SyncResult> sync();

  // Observable sync state
  Stream<SyncState> get stateStream;

  // Cleanup
  Future<void> dispose();
}
```

### `sync()` → `Future<SyncResult>`

Runs the full two-step sync. Returns a `SyncResult` summary.

```dart
// Called internally by SyncScheduler and on reconnect.
// You can also call it directly via client.forceSync().
final result = await syncEngine.sync();
print('Synced ${result.totalRowsSynced} rows in ${result.duration}');
```

---

## DeltaSync

`DeltaSync` implements bandwidth-efficient synchronization by only fetching rows that changed since the last sync checkpoint.

### Protocol

```
1. Read SyncManifest → lastSyncAt for each table
2. Query Supabase: SELECT * FROM table WHERE updated_at > lastSyncAt
   (or full SELECT if no updatedAtField configured)
3. For each server row:
   a. Check if we have a conflicting local version
   b. Resolve conflict via ConflictResolver
4. Invalidate affected cache entries → next read gets fresh merged data
5. Write new checkpoint to SyncManifest (syncedAt = now, rowCount = N)
```

### Delta Query Example

```sql
-- Ultra generates this internally when updatedAtField = 'updated_at'
SELECT * FROM todos
WHERE updated_at > '2024-01-15T10:30:00Z'
ORDER BY updated_at
LIMIT 1000;
```

### First Run (No Checkpoint)

If no `lastSyncAt` exists in the manifest (first run, or after `clearCache()`), Ultra performs a **full table sync** up to 5000 rows:

```sql
SELECT * FROM todos LIMIT 5000;
```

### DeltaSyncResult

```dart
class DeltaSyncResult {
  final Map<String, TableSyncStats> tableStats;

  int get totalRowsFetched;
  int get totalConflicts;
  bool get hasErrors;
}

class TableSyncStats {
  final int rowsFetched;
  final int conflictsResolved;
  final String? error;    // null = success
  final bool success;
}
```

---

## SyncManifest

`SyncManifest` stores the last-synced timestamp for each table. It is used as the cursor for delta queries.

```dart
// Read the last sync time for a table
final lastSync = await manifest.lastSyncAt('todos');

// Record a new checkpoint after sync
await manifest.recordSync(
  'todos',
  syncedAt: DateTime.now().toUtc(),
  rowCount: 42,
);
```

The manifest is persisted in the same SQLite database as the cache (or in-memory on web).

---

## SyncScheduler

`SyncScheduler` runs periodic sync cycles on a configurable interval. It automatically pauses when the device goes offline and resumes on reconnect.

```dart
class SyncScheduler {
  final Duration interval;
  bool get isRunning;
  int get cycleCount;

  void start();
  void pause();  // Called when NetworkState.offline
  void resume(); // Called when NetworkState.online
  void stop();
  void dispose();
}
```

**Configuration:**

```dart
UltraConfig(
  periodicSyncInterval: const Duration(minutes: 5), // default
  // Set to Duration.zero to disable periodic sync entirely
)
```

---

## SyncState

`SyncState` is an immutable snapshot of the sync subsystem at a point in time. Emitted on `client.syncStateStream`.

```dart
class SyncState {
  final SyncStatus status;
  final DateTime? lastSuccessAt;
  final Object? lastError;
  final SyncResult? lastResult;
  final bool isOnline;
}
```

### SyncStatus Values

```dart
enum SyncStatus {
  idle,      // No sync running, no pending work
  syncing,   // Actively syncing (queue drain or delta fetch in progress)
  success,   // Last sync completed successfully
  failed,    // Last sync threw an error
  offline,   // Device is offline; sync paused
  queuing,   // Writing to offline queue (device offline)
}
```

---

## SyncResult

`SyncResult` summarizes a completed sync cycle.

```dart
class SyncResult {
  final DateTime startedAt;
  final DateTime completedAt;
  final Duration duration;
  final int operationsDrained;   // Queue operations replayed
  final int totalRowsSynced;     // Delta rows fetched across all tables
  final int conflictsResolved;   // Conflicts detected and resolved
  final bool hasErrors;
  final List<String> errorMessages;
}
```

---

## Listening to Sync State

### StreamBuilder

```dart
StreamBuilder<SyncState>(
  stream: client.syncStateStream,
  builder: (context, snap) {
    final state = snap.data;
    if (state == null) return const SizedBox.shrink();

    return Row(children: [
      _statusIcon(state.status),
      const SizedBox(width: 8),
      Text(_statusLabel(state)),
    ]);
  },
)

String _statusLabel(SyncState state) {
  switch (state.status) {
    case SyncStatus.idle:     return 'Up to date';
    case SyncStatus.syncing:  return 'Syncing…';
    case SyncStatus.success:
      return 'Synced ${_ago(state.lastSuccessAt!)}';
    case SyncStatus.failed:   return 'Sync failed';
    case SyncStatus.offline:  return 'Offline';
    case SyncStatus.queuing:  return 'Saving offline…';
  }
}
```

### Manual Trigger

```dart
// Pull-to-refresh handler
Future<void> _onRefresh() async {
  await client.forceSync();
}
```

---

## Sync Error Handling

```dart
try {
  await client.forceSync();
} on SyncException catch (e) {
  print('Sync failed: ${e.message}');
  // e.cause contains the underlying error
} on QueueOperationFailedException catch (e) {
  print('Queue operation failed: ${e.operationId}');
} on EndpointUnreachableException {
  print('Supabase is unreachable');
}
```

See [Exceptions](11-exceptions.md) for the full hierarchy.

---

## Configuring Which Tables Are Synced

By default, Ultra syncs all tables that have cache entries. To control this:

```dart
UltraConfig(
  tableConfigs: {
    // Include in periodic sync with delta-sync support
    'todos': TableSyncConfig(
      syncEnabled: true,
      updatedAtField: 'updated_at',
    ),

    // Exclude from periodic sync (still synced on forceSync if needed)
    'messages': TableSyncConfig(
      syncEnabled: false,
    ),
  },
)
```

---

## Sync Flow Diagram

```
Device boots / comes online
        │
        ▼
ConnectivityMonitor.onReconnect
        │
        ▼
SyncEngine.sync()
        │
  ┌─────┴──────────────────────────────┐
  │         Step 1: Queue Drain         │
  │  readyOperations()                  │
  │    for each op:                     │
  │      replay to Supabase             │
  │      success → markCompleted()      │
  │      fail    → markFailed() + retry │
  └─────┬──────────────────────────────┘
        │
  ┌─────┴──────────────────────────────┐
  │         Step 2: Delta Sync          │
  │  for each table in config:          │
  │    lastSync = manifest.lastSyncAt() │
  │    fetch rows where updated_at >    │
  │           lastSync                  │
  │    for each row:                    │
  │      conflictResolver.resolve()     │
  │    cacheManager.invalidateTable()   │
  │    manifest.recordSync()            │
  └─────┬──────────────────────────────┘
        │
        ▼
  emit SyncState(status: success)
        │
        ▼
  SyncScheduler schedules next cycle
  (after periodicSyncInterval)
```
