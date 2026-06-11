# Conflict Resolution

A conflict occurs when the same record is modified both locally (while offline) and on the server (by another device or API). `supabase_flutter_ultra` detects and resolves conflicts automatically during the sync cycle.

---

## When Conflicts Happen

```
Device A (offline)          Server (Supabase)          Device B (online)
─────────────────           ─────────────────          ─────────────────
UPDATE todos SET            ← synced ←                 UPDATE todos SET
  title='My update'                                      title='Their update'
  (queued locally)

Device A comes online:
  → queue drains → sends UPDATE title='My update'
  → DeltaSync fetches server row: title='Their update'
  ← CONFLICT DETECTED
```

---

## ConflictPolicy

Five built-in strategies cover the most common scenarios:

```dart
enum ConflictPolicy {
  serverWins,      // Server version always takes precedence
  clientWins,      // Local version always takes precedence
  lastWriteWins,   // Whichever record has the later timestamp wins
  fieldLevelMerge, // Merge field-by-field, preferring the more recent value per field
  custom,          // Your async handler decides
}
```

Set globally or per-table:

```dart
UltraConfig(
  defaultConflictPolicy: ConflictPolicy.lastWriteWins,
  tableConfigs: {
    'todos':    TableSyncConfig(conflictPolicy: ConflictPolicy.serverWins),
    'drafts':   TableSyncConfig(conflictPolicy: ConflictPolicy.clientWins),
    'settings': TableSyncConfig(conflictPolicy: ConflictPolicy.fieldLevelMerge),
  },
)
```

---

## Strategy Details

### `serverWins`

The server record replaces the local record unconditionally.

**Implementation:**

```dart
// ConflictPolicy.serverWins
final winner = serverRecord; // server always wins
```

**Use when:**
- The server is the authority (admin writes, computed fields)
- Safety is more important than preserving local user edits
- You want the simplest, most predictable behaviour

```dart
// Example: product catalog managed by admins
'products': TableSyncConfig(conflictPolicy: ConflictPolicy.serverWins)
```

---

### `clientWins`

The local record replaces the server record unconditionally.

**Implementation:**

```dart
// ConflictPolicy.clientWins
final winner = localRecord; // local always wins
```

**Use when:**
- The local device is the authoritative source (personal data, user preferences)
- You never want offline edits to be overwritten

```dart
// Example: personal notes that only the user edits
'notes': TableSyncConfig(conflictPolicy: ConflictPolicy.clientWins)
```

---

### `lastWriteWins`

Compares timestamps and the record with the later `updated_at` (or `_sync_at`) wins.

**Implementation:**

```dart
// ConflictPolicy.lastWriteWins
final localTs  = DateTime.parse(localRecord['updated_at']  ?? localRecord['_sync_at']);
final serverTs = DateTime.parse(serverRecord['updated_at'] ?? serverRecord['_sync_at']);
final winner   = serverTs.isAfter(localTs) ? serverRecord : localRecord;
```

**Use when:**
- Multiple devices edit the same record independently
- You want the most recent change to win (eventual consistency)
- Your tables have reliable `updated_at` timestamps

```dart
// Example: shared todo list where last editor wins
'todos': TableSyncConfig(
  conflictPolicy: ConflictPolicy.lastWriteWins,
  updatedAtField: 'updated_at',
)
```

> **Warning:** Clocks can drift between devices. For critical data, prefer `fieldLevelMerge` or `custom`.

---

### `fieldLevelMerge`

Merges the local and server record field-by-field. For each field, the value from the record with the more recent `updated_at` timestamp is used.

**Implementation:**

```dart
// ConflictPolicy.fieldLevelMerge
final merged = {...serverRecord}; // start from server
for (final key in localRecord.keys) {
  if (localTs.isAfter(serverTs)) {
    merged[key] = localRecord[key]; // local field overrides
  }
}
```

**Use when:**
- Different fields are edited on different devices
- You want to preserve edits from both sides
- Rows have many independent fields

```dart
// Example: user profile where different sections are edited separately
'profiles': TableSyncConfig(
  conflictPolicy: ConflictPolicy.fieldLevelMerge,
  updatedAtField: 'updated_at',
)
```

---

### `custom`

Your async `ConflictHandler` callback decides the winner.

```dart
typedef ConflictHandler = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> localRecord,
  Map<String, dynamic> serverRecord,
);
```

**Setup:**

```dart
Future<Map<String, dynamic>> myConflictHandler(
  Map<String, dynamic> local,
  Map<String, dynamic> server,
) async {
  // Example: sum vote counts from both versions
  return {
    ...server,
    'vote_count': (local['vote_count'] as int) + (server['vote_count'] as int),
  };
}

await SupabaseUltra.initialize(
  supabaseUrl: '...',
  supabaseAnonKey: '...',
  config: UltraConfig(
    defaultConflictPolicy: ConflictPolicy.custom,
    customConflictHandler: myConflictHandler,
  ),
);
```

**Use when:**
- Business logic determines the winner (e.g. counters, CRDTs)
- You need to surface conflicts to the user for manual resolution
- You want to log conflicts for auditing

---

## ConflictResolver

`ConflictResolver` is the internal class that applies the policy and returns a `ConflictResolution`.

```dart
class ConflictResolver {
  Future<ConflictResolution> resolve({
    required String table,
    required dynamic recordId,
    required Map<String, dynamic> serverRecord,
    required TableSyncConfig config,
  });
}

class ConflictResolution {
  final Map<String, dynamic> winner; // The record that won
  final bool hadConflict;            // Whether a conflict was detected
  final ConflictPolicy appliedPolicy;
}
```

---

## ConflictRecord — Surfacing Conflicts to Users

When `ConflictPolicy.custom` is used and you want to let the user decide, store a `ConflictRecord`:

```dart
class ConflictRecord {
  final String id;
  final String table;
  final dynamic recordId;
  final Map<String, dynamic> localRecord;
  final Map<String, dynamic> serverRecord;
  final ConflictPolicy policy;
  final DateTime detectedAt;
  final bool isResolved;
  final Map<String, dynamic>? resolvedRecord;

  ConflictRecord markResolved(Map<String, dynamic> winner);
}
```

**Example: Conflict resolution UI**

```dart
Future<Map<String, dynamic>> presentConflictToUser(
  Map<String, dynamic> local,
  Map<String, dynamic> server,
) async {
  // Store for display
  final record = ConflictRecord(
    id: uuid(),
    table: 'notes',
    recordId: local['id'],
    localRecord: local,
    serverRecord: server,
    policy: ConflictPolicy.custom,
    detectedAt: DateTime.now(),
  );

  // Push to conflict UI and await user choice
  final resolved = await Navigator.push(
    navigatorKey.currentContext!,
    MaterialPageRoute(
      builder: (_) => ConflictResolutionScreen(conflict: record),
    ),
  );

  return resolved ?? server; // Default to server if user dismisses
}
```

---

## Vector Clock (Advanced)

For distributed systems requiring causal ordering, Ultra includes a `VectorClock` implementation:

```dart
// Device A writes
var clockA = VectorClock({'A': 1, 'B': 0});

// Device B writes concurrently  
var clockB = VectorClock({'A': 0, 'B': 1});

// On sync — neither happens-before the other
clockA.happensBefore(clockB);    // false
clockB.happensBefore(clockA);    // false
clockA.isConcurrentWith(clockB); // true → CONFLICT

// Merge clocks (take component-wise max)
final merged = clockA.merge(clockB);
// → VectorClock({'A': 1, 'B': 1})

// Increment on local write
final updated = clockA.increment('A');
// → VectorClock({'A': 2, 'B': 0})
```

Vector clocks are an advanced feature for custom conflict detection beyond timestamp comparison.

---

## Conflict Resolution Decision Tree

```
Record changed locally AND on server?
         │
         ├── No → No conflict, use server version (delta sync)
         │
         └── Yes → CONFLICT
                    │
          ┌─────────┼─────────────────────┐
          ▼         ▼                     ▼
     serverWins  clientWins       lastWriteWins
     (server)    (local)        (compare timestamps)
                                       │
                              ┌────────┴────────┐
                              ▼                 ▼
                        fieldLevelMerge       custom
                        (per-field ts)    (your handler)
```

---

## Choosing a Strategy

| Scenario | Recommended Policy |
|----------|--------------------|
| Admin-managed data (products, catalog) | `serverWins` |
| Personal user data (notes, preferences) | `clientWins` |
| Collaborative editing (shared todos) | `lastWriteWins` |
| Rich records with independent sections | `fieldLevelMerge` |
| Business rules / counters / CRDTs | `custom` |
| Audit trail / user-visible conflicts | `custom` + `ConflictRecord` |
