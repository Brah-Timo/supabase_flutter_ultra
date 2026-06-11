# Getting Started

`supabase_flutter_ultra` is an offline-first Flutter wrapper around `supabase_flutter`. It adds transparent caching, an offline write queue, delta sync, conflict resolution, and buffered realtime — all behind a single `UltraClient` facade.

---

## Prerequisites

- Flutter ≥ 3.16 / Dart ≥ 3.3
- A Supabase project (URL + anon key)
- `supabase_flutter` already set up (or let Ultra manage it)

---

## Installation

Add to your `pubspec.yaml`:

```yaml
dependencies:
  supabase_flutter_ultra: ^0.1.0
```

Then run:

```bash
flutter pub get
```

---

## Supabase SQL Setup (Recommended)

Before initializing the package, add sync-tracking columns to every table you want to delta-sync:

```sql
-- Run in Supabase SQL Editor for each table you want to sync
ALTER TABLE todos
  ADD COLUMN IF NOT EXISTS updated_at  TIMESTAMPTZ DEFAULT now(),
  ADD COLUMN IF NOT EXISTS _sync_at      TIMESTAMPTZ DEFAULT now(),
  ADD COLUMN IF NOT EXISTS _sync_version INTEGER     DEFAULT 0;

-- Trigger to keep updated_at fresh on every row change
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER todos_updated_at
  BEFORE UPDATE ON todos
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
```

See [SQL Setup](13-sql-setup.md) for the complete schema.

---

## Initialization

Call `SupabaseUltra.initialize()` once, before `runApp()`:

```dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SupabaseUltra.initialize(
    supabaseUrl: 'https://your-project.supabase.co',
    supabaseAnonKey: 'your-anon-key',
  );

  runApp(const MyApp());
}
```

### With Custom Configuration

```dart
await SupabaseUltra.initialize(
  supabaseUrl: 'https://your-project.supabase.co',
  supabaseAnonKey: 'your-anon-key',
  config: UltraConfig(
    // Default cache policy for all tables
    defaultCachePolicy: CachePolicy.conservative,

    // Run a background sync every 5 minutes
    periodicSyncInterval: const Duration(minutes: 5),

    // How many offline writes to buffer before rejecting
    maxQueueSize: 500,

    // Per-table overrides
    tableConfigs: {
      'todos': TableSyncConfig(
        cachePolicy: CachePolicy.aggressive,
        updatedAtField: 'updated_at',
        conflictPolicy: ConflictPolicy.lastWriteWins,
      ),
      'messages': TableSyncConfig(
        cachePolicy: CachePolicy.noCache,   // always fresh
        conflictPolicy: ConflictPolicy.serverWins,
      ),
    },
  ),
);
```

---

## Getting the Client

```dart
final client = SupabaseUltra.instance.client;
```

The `client` is an `UltraClient` — your single entry point for reads, writes, sync, and realtime.

---

## Quick Start Examples

### Read Data (with Cache)

```dart
final client = SupabaseUltra.instance.client;

// Returns cached data if available; falls back to network
final todos = await client
    .ultra('todos')
    .select()
    .eq('user_id', userId)
    .order('created_at', ascending: false)
    .limit(50)
    .fetch();

for (final todo in todos) {
  print('${todo['title']} — done: ${todo['is_done']}');
}
```

### Insert (Queued if Offline)

```dart
await client.ultra('todos').insert({
  'title': 'Buy groceries',
  'user_id': userId,
  'is_done': false,
});
// If offline → written to queue, synced on reconnect
// If online  → written directly to Supabase
```

### Update

```dart
await client.ultra('todos').update(
  {'is_done': true},
  eq: {'id': todoId},
);
```

### Delete

```dart
await client.ultra('todos').delete(eq: {'id': todoId});
```

### Upsert

```dart
await client.ultra('todos').upsert({
  'id': existingId,
  'title': 'Updated title',
  'is_done': false,
});
```

---

## Reactive UI with StreamBuilder

```dart
StreamBuilder<SyncState>(
  stream: client.syncStateStream,
  builder: (context, snap) {
    final state = snap.data;
    if (state?.status == SyncStatus.syncing) {
      return const CircularProgressIndicator();
    }
    return const Icon(Icons.check_circle, color: Colors.green);
  },
)
```

---

## Network Status Banner

```dart
StreamBuilder<bool>(
  stream: client.networkStateStream.map((s) => s.isOnline),
  builder: (context, snap) {
    final online = snap.data ?? true;
    if (online) return const SizedBox.shrink();
    return Container(
      color: Colors.orange,
      padding: const EdgeInsets.all(8),
      child: const Text('You are offline — changes will sync when reconnected'),
    );
  },
)
```

---

## Manual Sync

Trigger a sync at any time:

```dart
await client.forceSync();
```

---

## Cleanup

In app lifecycle / test teardown:

```dart
await SupabaseUltra.instance.dispose();
```

---

## Platform Notes

| Platform | Cache Storage | Queue Storage |
|----------|--------------|---------------|
| Android  | SQLite (sqflite) | SQLite |
| iOS      | SQLite (sqflite) | SQLite |
| macOS    | SQLite (sqflite) | SQLite |
| Windows  | SQLite (sqflite) | SQLite |
| Linux    | SQLite (sqflite) | SQLite |
| Web      | In-memory        | In-memory |

On web, data does not persist across page reloads. For persistent web storage, use IndexedDB via a custom `CacheStorage` implementation.

---

## Next Steps

- [Configuration Reference](03-configuration.md) — all `UltraConfig` and `TableSyncConfig` options
- [Query Builder](10-query-builder.md) — full filter and write API
- [Cache System](04-cache.md) — understand cache strategies
- [Conflict Resolution](07-conflict-resolution.md) — handle sync conflicts
- [Architecture](15-architecture.md) — how it all fits together
