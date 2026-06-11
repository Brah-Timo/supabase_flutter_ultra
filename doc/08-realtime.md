# Realtime

`supabase_flutter_ultra` wraps Supabase's native realtime channels with offline awareness: events received while offline are buffered in memory and replayed to subscribers when the device reconnects.

---

## Architecture

```
Supabase Realtime WebSocket
        │
        ▼
  UltraRealtime
        │
   ┌────┴─────┐
   │ Online?  │
   │  YES     │ → emit to UltraChannelSubscription listeners immediately
   │  NO      │ → EventBuffer.add(event)   (persist in memory up to maxAge)
   └────┬─────┘
        │
   On reconnect:
        ▼
  RealtimeReconciler.reconcile(bufferedEvents)
        │ Applies INSERT/UPDATE/DELETE to CacheManager
        ▼
  Cache updated → next read returns fresh data
```

---

## UltraRealtime

`UltraRealtime` is the entry point for all realtime subscriptions. Accessed via `client.realtime`.

```dart
final rt = SupabaseUltra.instance.client.realtime;
```

### `channel(String table)` → `UltraChannel`

Creates (or returns a cached) channel for the given table.

```dart
final channel = rt.channel('todos');
```

---

## UltraChannel

`UltraChannel` is a fluent builder for realtime subscriptions on a single table.

### Methods

```dart
class UltraChannel {
  // Subscribe to all events (INSERT, UPDATE, DELETE)
  UltraChannel onAll(void Function(RealtimeEvent event) handler);

  // Subscribe to a specific event type
  UltraChannel on(String eventType, void Function(RealtimeEvent event) handler);
  // eventType: 'INSERT' | 'UPDATE' | 'DELETE' | '*'

  // Activate the subscription
  UltraChannelSubscription listen();
}
```

### Usage

```dart
// Subscribe to all changes on 'todos'
final sub = client.realtime
    .channel('todos')
    .onAll((event) {
      switch (event.eventType) {
        case 'INSERT':
          print('New todo: ${event.record['title']}');
        case 'UPDATE':
          print('Updated: ${event.record['id']}');
        case 'DELETE':
          print('Deleted: ${event.record['id']}');
      }
    })
    .listen();

// Later: clean up
await sub.cancel();
```

### Subscribe to Specific Events

```dart
final sub = client.realtime
    .channel('messages')
    .on('INSERT', (event) {
      _appendMessage(event.record);
    })
    .on('DELETE', (event) {
      _removeMessage(event.record['id']);
    })
    .listen();
```

---

## UltraChannelSubscription

The object returned by `.listen()`. Use it to cancel the subscription.

```dart
class UltraChannelSubscription {
  Future<void> cancel();
  bool get isActive;
}
```

---

## RealtimeEvent

Each event delivered to your handler:

```dart
class RealtimeEvent {
  final String channel;    // Table name
  final String eventType;  // 'INSERT' | 'UPDATE' | 'DELETE'
  final Map<String, dynamic> record;     // The new row data
  final Map<String, dynamic>? oldRecord; // Previous row (UPDATE only)
  final DateTime receivedAt;
}
```

---

## Offline Buffering

When the device goes offline, Ultra intercepts realtime events and stores them in an `EventBuffer` instead of delivering them to listeners immediately.

### EventBuffer

```dart
class EventBuffer {
  final Duration maxAge;    // Default: 30 minutes
  final int maxEvents;      // Default: 500 events

  void add(BufferedRealtimeEvent event);

  // Drain all events for a specific channel (clears them)
  List<BufferedRealtimeEvent> drainChannel(String channel);

  // Drain all events across all channels
  List<BufferedRealtimeEvent> drainAll();

  void clear();
  int get length;
  bool get isEmpty;
}
```

**Eviction rules:**
- Events older than `maxAge` are automatically dropped when the buffer is accessed
- If the buffer hits `maxEvents`, the oldest events are evicted first (FIFO)
- Events are in-memory only — they are **not** persisted across app restarts

### Configuring the Buffer

```dart
UltraConfig(
  // Set via UltraRealtime constructor (internal):
  // eventBufferMaxAge: const Duration(minutes: 30),
  // eventBufferMaxEvents: 500,
)
```

---

## Reconnect Replay (RealtimeReconciler)

When connectivity is restored, `RealtimeReconciler` applies buffered events to the local cache in chronological order:

```dart
// Internal — called automatically on reconnect
final result = await reconciler.reconcile(bufferedEvents);
print('Applied: ${result.applied}, Skipped: ${result.skipped}');
```

**Event application:**
- `INSERT` → `cacheManager.applyOptimisticUpdate(..., operationType: 'insert')`
- `UPDATE` → `cacheManager.applyOptimisticUpdate(..., operationType: 'update')`
- `DELETE` → `cacheManager.applyOptimisticUpdate(..., operationType: 'delete')`

After reconciliation, any `StreamBuilder` watching the affected cache keys will rebuild with the fresh data.

---

## Realtime + Cache Integration

Realtime events automatically update the local cache. This means:

1. User opens app → `fetch()` hits cache or Supabase → renders data
2. Another user inserts a row → realtime fires `INSERT`
3. Ultra applies the update to cache
4. UI rebuilds instantly (if using `StreamBuilder` on a reactive store)

```dart
// Reactive pattern with realtime
class TodoListWidget extends StatefulWidget { ... }

class _TodoListWidgetState extends State<TodoListWidget> {
  List<Map<String, dynamic>> _todos = [];
  UltraChannelSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _loadTodos();

    // Subscribe to realtime changes
    _sub = client.realtime
        .channel('todos')
        .onAll((_) => _loadTodos()) // Reload on any change
        .listen();
  }

  Future<void> _loadTodos() async {
    final todos = await client
        .ultra('todos')
        .select()
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .fetch();
    setState(() => _todos = todos);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: _todos.length,
      itemBuilder: (_, i) => TodoTile(todo: _todos[i]),
    );
  }
}
```

---

## Supabase Row-Level Security (RLS) and Realtime

Realtime events respect Supabase RLS policies. Only events for rows visible to the authenticated user are delivered. Ensure your RLS policies are set up correctly:

```sql
-- Allow users to subscribe to their own todos
CREATE POLICY "users can see own todos realtime"
  ON todos FOR SELECT
  USING (auth.uid() = user_id);

-- Enable realtime for the table
ALTER PUBLICATION supabase_realtime ADD TABLE todos;
```

---

## Error Handling

```dart
// If the realtime connection drops and reconnect fails:
client.networkStateStream.listen((state) {
  if (state == NetworkState.reachabilityFailed) {
    // Supabase is unreachable — realtime events are buffered
    showSnackbar('Offline — changes will sync on reconnect');
  }
});
```

---

## Limitations

| Limitation | Notes |
|------------|-------|
| Buffer is in-memory | Buffered events are lost if the app is killed while offline |
| Buffer max age | Events older than 30 minutes (default) are dropped |
| Buffer max size | At most 500 events (default) are buffered |
| No offline realtime persistence | For guaranteed delivery, use the offline queue for writes |
| Realtime requires auth | Anonymous realtime is blocked by default in Supabase |

For long-running offline scenarios (>30 min), rely on `DeltaSync` instead of the realtime buffer — it will catch up all server-side changes via `updated_at` queries.
