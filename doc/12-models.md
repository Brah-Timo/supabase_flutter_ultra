# Models

`supabase_flutter_ultra` defines four domain model classes used across the caching, queuing, conflict, and sync subsystems.

---

## SyncMetadata

`SyncMetadata` is injected into every locally managed record to track its synchronization state. It uses four hidden columns in your Supabase table (`_sync_at`, `_sync_version`, `_is_dirty`, `_is_local_only`).

```dart
@immutable
class SyncMetadata {
  final DateTime? syncAt;       // When this record was last synced
  final int syncVersion;        // Monotonically increasing version counter
  final bool isDirty;           // Has pending local changes not yet synced
  final bool isLocalOnly;       // Created offline, not yet confirmed by server

  const SyncMetadata({
    this.syncAt,
    this.syncVersion = 0,
    this.isDirty = false,
    this.isLocalOnly = false,
  });
}
```

### Constants

```dart
// Initial state for a new locally-created record
SyncMetadata.initial
// → SyncMetadata(isLocalOnly: true, isDirty: true)
```

### Serialization

```dart
// Converts to map for SQLite storage
Map<String, dynamic> toMap() => {
  '_sync_at':       syncAt?.toUtc().toIso8601String(),
  '_sync_version':  syncVersion,
  '_is_dirty':      isDirty,
  '_is_local_only': isLocalOnly,
};

// Parses from a Supabase row map
factory SyncMetadata.fromMap(Map<String, dynamic> map);
```

### Usage Example

```dart
// Parse metadata from a row returned by fetch()
final row = await client.ultra('todos').select().eq('id', id).fetch().first;
final meta = SyncMetadata.fromMap(row);

if (meta.isDirty) {
  print('This record has unsaved changes');
}
if (meta.isLocalOnly) {
  print('This record was created offline and not yet confirmed');
}
if (meta.syncAt != null) {
  print('Last synced: ${meta.syncAt}');
}
```

### SQL Columns Required

```sql
ALTER TABLE todos
  ADD COLUMN IF NOT EXISTS _sync_at      TIMESTAMPTZ DEFAULT now(),
  ADD COLUMN IF NOT EXISTS _sync_version INTEGER     DEFAULT 0,
  ADD COLUMN IF NOT EXISTS _is_dirty     BOOLEAN     DEFAULT false,
  ADD COLUMN IF NOT EXISTS _is_local_only BOOLEAN    DEFAULT false;
```

See [SQL Setup](13-sql-setup.md) for the complete schema.

---

## LocalRecord

`LocalRecord` wraps a raw row map and its `SyncMetadata`, making it easy to distinguish between synced, pending, and locally-only records in your UI.

```dart
@immutable
class LocalRecord {
  final Map<String, dynamic> data; // Row data (sync columns stripped)
  final SyncMetadata meta;

  // Convenience accessors
  dynamic get id       => data['id'];
  bool get isSynced    => !meta.isDirty && !meta.isLocalOnly;
  bool get isPending   => meta.isDirty || meta.isLocalOnly;
}
```

### Factory Constructor

```dart
factory LocalRecord.fromMap(Map<String, dynamic> map)
```

Splits the raw map into `data` (non-sync keys) and `meta` (sync keys starting with `_sync_` or `_is_`).

### Usage Example

```dart
final rows = await client.ultra('todos').select().fetch();
final records = rows.map(LocalRecord.fromMap).toList();

// Filter pending records to show a sync indicator
final pending = records.where((r) => r.isPending).toList();
print('${pending.length} records waiting to sync');

// Render in ListView with sync status
ListView.builder(
  itemCount: records.length,
  itemBuilder: (_, i) {
    final record = records[i];
    return ListTile(
      title: Text(record.data['title'] as String),
      trailing: record.isPending
          ? const Icon(Icons.cloud_upload, color: Colors.orange)
          : const Icon(Icons.cloud_done, color: Colors.green),
    );
  },
)
```

### Data vs Meta Fields

`LocalRecord.data` contains only non-sync columns — it strips out:
- `_sync_at`
- `_sync_version`
- `_is_dirty`
- `_is_local_only`

This keeps your model parsing code clean:

```dart
// Safe to pass to Todo.fromMap — no sync fields present
final todo = Todo.fromMap(localRecord.data);
```

---

## ConflictRecord

`ConflictRecord` represents a conflict that was detected but not automatically resolved — typically when `ConflictPolicy.custom` is used and you want to surface the conflict to the user.

```dart
@immutable
class ConflictRecord {
  final String id;                       // UUID for this conflict
  final String table;                    // Table where conflict occurred
  final dynamic recordId;                // Primary key of the conflicting record
  final Map<String, dynamic> localRecord;  // Local (offline) version
  final Map<String, dynamic> serverRecord; // Server version
  final ConflictPolicy policy;           // Policy in effect when detected
  final DateTime detectedAt;             // When this was detected
  final bool isResolved;                 // Has the user/app resolved it?
  final Map<String, dynamic>? resolvedRecord; // Winning record after resolution
}
```

### Resolution

```dart
// After the user picks a winner:
final resolved = conflict.markResolved(winnerRecord);
// → ConflictRecord with isResolved = true, resolvedRecord = winnerRecord
```

### Serialization

```dart
Map<String, dynamic> toMap() // For local storage (SQLite / local DB)
```

### Usage Example — Conflict Resolution Screen

```dart
class ConflictResolutionScreen extends StatelessWidget {
  final ConflictRecord conflict;
  const ConflictResolutionScreen({super.key, required this.conflict});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Resolve Conflict')),
      body: Column(children: [
        const Text('Two versions of this record exist. Choose which to keep:'),
        const SizedBox(height: 16),
        _RecordCard(
          title: 'Your version (local)',
          record: conflict.localRecord,
          onSelect: () => Navigator.pop(context, conflict.localRecord),
        ),
        const SizedBox(height: 8),
        _RecordCard(
          title: 'Server version',
          record: conflict.serverRecord,
          onSelect: () => Navigator.pop(context, conflict.serverRecord),
        ),
      ]),
    );
  }
}
```

---

## QueuedOperation

`QueuedOperation` is the serialized form of a pending write stored in the offline queue.

```dart
@immutable
class QueuedOperation {
  final String id;                  // UUID v4 — unique queue ID
  final String table;               // Target Supabase table
  final OperationType type;         // insert | update | delete | upsert
  final Map<String, dynamic> data;  // Row data to write
  final String primaryKey;          // PK column (usually 'id')
  final DateTime createdAt;         // When queued (device local time, UTC)
  final int retryCount;             // Times attempted
  final DateTime? nextRetryAt;      // When to try next (null = now)
  final String? idempotencyKey;     // Prevents double-writes
  final String? conflictPolicyOverride; // Per-operation conflict policy
}
```

### Derived Properties

```dart
dynamic get recordId     => data[primaryKey]; // PK value
bool get isReadyForRetry =>
    nextRetryAt == null || DateTime.now().isAfter(nextRetryAt!);
```

### OperationType

```dart
enum OperationType { insert, update, delete, upsert }
```

### Serialization

```dart
// To SQLite
Map<String, dynamic> toMap();

// From SQLite
factory QueuedOperation.fromMap(Map<String, dynamic> map);

// Partial update (retry scheduling)
QueuedOperation copyWith({int? retryCount, DateTime? nextRetryAt, String? idempotencyKey});
```

### SQLite Schema

```sql
CREATE TABLE operation_queue (
  id                       TEXT PRIMARY KEY,
  table_name               TEXT NOT NULL,
  operation_type           TEXT NOT NULL,   -- 'insert' | 'update' | 'delete' | 'upsert'
  data                     TEXT NOT NULL,   -- JSON-encoded map
  primary_key              TEXT NOT NULL DEFAULT 'id',
  created_at               TEXT NOT NULL,
  retry_count              INTEGER NOT NULL DEFAULT 0,
  next_retry_at            TEXT,
  idempotency_key          TEXT,
  conflict_policy_override TEXT,
  status                   TEXT NOT NULL DEFAULT 'pending'
);
```

### Inspecting the Queue

```dart
// Advanced: inspect pending operations directly
final pending = await operationQueue.readyOperations();
for (final op in pending) {
  print(
    '[${op.type.name}] ${op.table} — '
    'record: ${op.recordId}, '
    'retries: ${op.retryCount}, '
    'ready: ${op.isReadyForRetry}',
  );
}
```

---

## Model Relationships

```
SyncMetadata ──────────────────── embedded in ──► LocalRecord.meta
LocalRecord.data ──────────────── parsed by ───► Your domain model (Todo, Profile, etc.)

ConflictRecord.localRecord ──────► Map<String, dynamic> (raw row)
ConflictRecord.serverRecord ─────► Map<String, dynamic> (raw row)

QueuedOperation.data ────────────► Map<String, dynamic> to write to Supabase
QueuedOperation.type ────────────► OperationType (insert/update/delete/upsert)
```
