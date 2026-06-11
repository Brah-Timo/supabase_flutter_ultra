# Query Builder

The query builder API is the primary way to read and write data through `supabase_flutter_ultra`. It mirrors the familiar Supabase/PostgREST filter syntax while adding offline-first behaviour transparently.

---

## Entry Point

```dart
final client = SupabaseUltra.instance.client;
final builder = client.ultra('table_name'); // UltraQueryBuilder
```

---

## UltraQueryBuilder

`UltraQueryBuilder` is the root builder returned by `client.ultra(table)`.

```dart
class UltraQueryBuilder {
  // ── Read chain ────────────────────────────────────────────────
  UltraFilterBuilder select([String columns = '*']);

  // Convenience shorthand: select all + apply a filter immediately
  UltraFilterBuilder eq(String column, dynamic value);

  // ── Write operations ─────────────────────────────────────────
  Future<UltraWriteResult> insert(Map<String, dynamic> data, {String? conflictPolicyOverride});
  Future<UltraWriteResult> update(Map<String, dynamic> data, {required Map<String, dynamic> eq});
  Future<UltraWriteResult> delete({required Map<String, dynamic> eq});
  Future<UltraWriteResult> upsert(Map<String, dynamic> data, {String? conflictPolicyOverride});
}
```

---

## Read API — UltraFilterBuilder

After calling `.select()`, you get a `UltraFilterBuilder` that supports filter chaining and terminates with `.fetch()`.

### Filter Methods

| Method | SQL equivalent | Example |
|--------|----------------|---------|
| `.eq(col, val)` | `WHERE col = val` | `.eq('user_id', uid)` |
| `.neq(col, val)` | `WHERE col != val` | `.neq('status', 'deleted')` |
| `.gt(col, val)` | `WHERE col > val` | `.gt('score', 100)` |
| `.gte(col, val)` | `WHERE col >= val` | `.gte('age', 18)` |
| `.lt(col, val)` | `WHERE col < val` | `.lt('price', 50.0)` |
| `.lte(col, val)` | `WHERE col <= val` | `.lte('rating', 5)` |
| `.like(col, pat)` | `WHERE col LIKE pat` | `.like('name', 'John%')` |
| `.ilike(col, pat)` | `WHERE col ILIKE pat` | `.ilike('title', '%flutter%')` |
| `.inFilter(col, vals)` | `WHERE col IN (vals)` | `.inFilter('id', ['a','b','c'])` |

### Sorting and Pagination

```dart
.order(String column, {bool ascending = true})
.limit(int count)
```

### `.fetch()` — Terminal Read

Executes the query, applying the configured `CachePolicy`:

```dart
Future<List<Map<String, dynamic>>> fetch()
```

The returned list is always `List<Map<String, dynamic>>` — raw row data. Parse into your models in the repository layer.

---

## Read Examples

### Basic Fetch

```dart
final todos = await client
    .ultra('todos')
    .select()
    .fetch();
```

### Filtered Fetch

```dart
final myTodos = await client
    .ultra('todos')
    .select('id, title, is_done, created_at')
    .eq('user_id', currentUserId)
    .eq('is_done', false)
    .order('created_at', ascending: false)
    .limit(20)
    .fetch();
```

### Full-Text Style Search

```dart
final results = await client
    .ultra('articles')
    .select('id, title, summary')
    .ilike('title', '%offline%')
    .limit(10)
    .fetch();
```

### Filter by List (IN clause)

```dart
final specificTodos = await client
    .ultra('todos')
    .select()
    .inFilter('id', ['abc123', 'def456', 'ghi789'])
    .fetch();
```

### Range Query

```dart
final recent = await client
    .ultra('events')
    .select()
    .gt('created_at', DateTime.now().subtract(const Duration(days: 7)).toIso8601String())
    .order('created_at', ascending: false)
    .fetch();
```

---

## Write API

All write methods return `UltraWriteResult`. When offline, writes are queued — the result reflects the queue status, not a Supabase response.

### `insert(data)` → `Future<UltraWriteResult>`

```dart
final result = await client.ultra('todos').insert({
  'title': 'Buy groceries',
  'user_id': userId,
  'is_done': false,
});

if (result.isQueued) {
  print('Queued (offline) — will sync on reconnect');
} else {
  print('Written to Supabase: ${result.data}');
}
```

### `update(data, {eq})` → `Future<UltraWriteResult>`

The `eq` map specifies the WHERE condition:

```dart
await client.ultra('todos').update(
  {'is_done': true, 'done_at': DateTime.now().toIso8601String()},
  eq: {'id': todoId},
);
```

### `delete({eq})` → `Future<UltraWriteResult>`

```dart
await client.ultra('todos').delete(eq: {'id': todoId});
```

### `upsert(data)` → `Future<UltraWriteResult>`

Insert-or-update using the primary key:

```dart
await client.ultra('profiles').upsert({
  'id': userId,
  'display_name': 'Alice',
  'avatar_url': 'https://example.com/avatar.png',
});
```

---

## UltraWriteResult

Every write returns a `UltraWriteResult`:

```dart
class UltraWriteResult {
  final bool isQueued;          // true = written to offline queue
  final bool isSuccess;         // true = written to Supabase directly
  final List<Map<String, dynamic>>? data; // returned rows (if online)
  final String? queuedOperationId;        // ID in the offline queue
  final Object? error;          // non-null if the operation failed entirely

  bool get isError => error != null;
}
```

### Handling Write Results

```dart
final result = await client.ultra('todos').insert({'title': 'Test'});

if (result.isError) {
  showError('Write failed: ${result.error}');
} else if (result.isQueued) {
  showSnackbar('Saved offline — will sync when back online');
} else {
  showSnackbar('Saved!');
}
```

---

## Offline Write Behaviour

When `isOnline == false`:

1. The write is serialized into a `QueuedOperation` with a UUID
2. It is persisted to SQLite (mobile/desktop) or memory (web)
3. An optimistic update is applied to the local cache immediately
4. The UI reflects the write instantly — no waiting
5. On reconnect, the operation is replayed to Supabase in queue order

```dart
// Example: insert while offline
// → result.isQueued = true
// → todo appears in the list immediately (optimistic)
// → next sync → written to Supabase
// → delta sync fetches server confirmation → cache updated
```

---

## Cache Policy per Query (Advanced)

By default, queries use the `CachePolicy` from `TableSyncConfig` or the global `UltraConfig.defaultCachePolicy`. For one-off overrides, you can currently configure the policy via `TableSyncConfig`. A per-query override API may be added in a future version.

---

## Chaining Filters

Filters are additive (logical AND). There is no built-in OR filter — for OR queries, use `client.raw` directly:

```dart
// AND: todos belonging to user AND not done
final todos = await client
    .ultra('todos')
    .select()
    .eq('user_id', userId)
    .eq('is_done', false)
    .fetch();

// OR: Use raw Supabase client
final result = await client.raw
    .from('todos')
    .select()
    .or('user_id.eq.$userId,shared.eq.true')
    .execute();
```

---

## Model Mapping Pattern

```dart
class Todo {
  final String id;
  final String title;
  final bool isDone;
  final DateTime createdAt;

  const Todo({
    required this.id,
    required this.title,
    required this.isDone,
    required this.createdAt,
  });

  factory Todo.fromMap(Map<String, dynamic> map) => Todo(
    id: map['id'] as String,
    title: map['title'] as String,
    isDone: map['is_done'] as bool,
    createdAt: DateTime.parse(map['created_at'] as String),
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'title': title,
    'is_done': isDone,
    'created_at': createdAt.toIso8601String(),
  };
}

// Repository usage
Future<List<Todo>> fetchTodos(String userId) async {
  final rows = await client
      .ultra('todos')
      .select()
      .eq('user_id', userId)
      .order('created_at', ascending: false)
      .fetch();
  return rows.map(Todo.fromMap).toList();
}
```

---

## QueryInterceptor (Internal)

`QueryInterceptor` sits between `UltraFilterBuilder.fetch()` and the actual Supabase client. It applies the `CachePolicy` to decide whether to read from cache or network:

```dart
// Internal logic (simplified)
Future<List<Map<String, dynamic>>> intercept({
  required String cacheKey,
  required CachePolicy policy,
  required Future<List<Map<String, dynamic>>> Function() networkFetcher,
}) async {
  switch (policy.strategy) {
    case CacheStrategy.networkFirst:
      try {
        final data = await networkFetcher();
        await cacheManager.set(cacheKey, data, policy);
        return data;
      } catch (_) {
        if (policy.serveStaleOnError) {
          return (await cacheManager.get(cacheKey))?.data ?? [];
        }
        rethrow;
      }

    case CacheStrategy.cacheFirst:
      final cached = await cacheManager.get(cacheKey);
      if (cached != null && !cached.isExpired) return cached.data;
      final data = await networkFetcher();
      await cacheManager.set(cacheKey, data, policy);
      return data;

    case CacheStrategy.noCache:
      return networkFetcher();

    // ... other strategies
  }
}
```
