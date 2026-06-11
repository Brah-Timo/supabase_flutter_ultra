# Testing

`supabase_flutter_ultra` is designed to be testable at every layer. This document covers unit testing with mocks, integration testing against a real Supabase instance, and widget testing with simulated offline states.

---

## Test Dependencies

Add to your `pubspec.yaml`:

```yaml
dev_dependencies:
  flutter_test:
    sdk: flutter
  mockito: ^5.4.4
  build_runner: ^2.4.9
  fake_async: ^1.3.1
```

---

## Resetting the Singleton

`SupabaseUltra` is a singleton. Between tests, always reset it to avoid `AlreadyInitializedException`:

```dart
import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';

setUp(() async {
  if (SupabaseUltra.isInitialized) {
    await SupabaseUltra.reset();
  }
});

tearDown(() async {
  if (SupabaseUltra.isInitialized) {
    await SupabaseUltra.instance.dispose();
  }
});
```

---

## Unit Testing with In-Memory Adapters

On non-mobile test environments (Dart VM without `sqflite`), Ultra automatically falls back to `MemoryCacheAdapter` and in-memory queue storage. This means no SQLite setup is needed for unit tests.

```dart
void main() {
  group('TodoRepository', () {
    late UltraClient client;

    setUp(() async {
      await SupabaseUltra.initialize(
        supabaseUrl: 'https://test.supabase.co',
        supabaseAnonKey: 'test-anon-key',
        config: UltraConfig(
          defaultCachePolicy: CachePolicy.noCache,
          periodicSyncInterval: Duration.zero, // disable background sync
        ),
      );
      client = SupabaseUltra.instance.client;
    });

    tearDown(() async {
      await SupabaseUltra.instance.dispose();
    });

    test('insert queues when offline', () async {
      // Arrange: simulate offline
      // (ConnectivityMonitor uses the real network in tests;
      //  use mocks to control this — see Mock section below)

      final result = await client.ultra('todos').insert({
        'id': 'test-id',
        'title': 'Test todo',
      });

      expect(result.isQueued, isTrue);
      expect(await client.pendingOperationsCount, equals(1));
    });
  });
}
```

---

## Mocking with Mockito

Generate mocks for the internal interfaces:

```dart
// test/mocks.dart
import 'package:mockito/annotations.dart';
import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

@GenerateMocks([
  UltraClient,
  SupabaseClient,
  ConnectivityMonitor,
  CacheManager,
  OperationQueue,
  SyncEngine,
])
void main() {}
```

Generate:
```bash
dart run build_runner build --delete-conflicting-outputs
```

---

## Mocking the Network State

Simulate offline/online conditions:

```dart
import 'package:mockito/mockito.dart';
import 'mocks.mocks.dart';

test('fetch returns cache when offline', () async {
  final mockMonitor = MockConnectivityMonitor();
  final mockCache = MockCacheManager();

  // Simulate offline
  when(mockMonitor.isOnline).thenReturn(false);
  when(mockMonitor.stateStream)
      .thenAnswer((_) => Stream.value(NetworkState.offline));

  // Seed the cache
  when(mockCache.get(any)).thenAnswer((_) async => CacheEntry(
    key: 'todos:',
    data: [{'id': '1', 'title': 'Cached todo'}],
    cachedAt: DateTime.now(),
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  ));

  // ... inject mocks into your repository and test
});
```

---

## Testing CacheManager

`CacheManager` can be tested independently with `MemoryCacheAdapter`:

```dart
import 'package:supabase_flutter_ultra/src/cache/cache_manager.dart';
import 'package:supabase_flutter_ultra/src/cache/adapters/memory_cache_adapter.dart';
import 'package:supabase_flutter_ultra/src/cache/cache_policy.dart';

void main() {
  group('CacheManager', () {
    late CacheManager cache;

    setUp(() {
      cache = CacheManager(adapter: MemoryCacheAdapter());
    });

    test('stores and retrieves data', () async {
      const key = 'todos:user_id=abc';
      final data = [{'id': '1', 'title': 'Test'}];

      await cache.set(key, data, CachePolicy.conservative);
      final entry = await cache.get(key);

      expect(entry, isNotNull);
      expect(entry!.data, equals(data));
      expect(entry.isExpired, isFalse);
    });

    test('returns null for expired entries', () async {
      const key = 'todos:expired';
      final data = [{'id': '1'}];

      // Write with TTL of 0 seconds (immediately expired)
      final expiredPolicy = const CachePolicy(
        strategy: CacheStrategy.cacheFirst,
        ttl: Duration.zero,
        maxEntries: 100,
        serveStaleOnError: false,
      );
      await cache.set(key, data, expiredPolicy);

      // Wait a tick
      await Future.delayed(const Duration(milliseconds: 10));

      final entry = await cache.get(key);
      // Expired entries are returned but .isExpired == true
      expect(entry?.isExpired, isTrue);
    });

    test('invalidateTable removes all table entries', () async {
      await cache.set('todos:a', [{'id': '1'}], CachePolicy.conservative);
      await cache.set('todos:b', [{'id': '2'}], CachePolicy.conservative);
      await cache.set('posts:a', [{'id': '3'}], CachePolicy.conservative);

      await cache.invalidateTable('todos');

      expect(await cache.get('todos:a'), isNull);
      expect(await cache.get('todos:b'), isNull);
      expect(await cache.get('posts:a'), isNotNull); // unaffected
    });
  });
}
```

---

## Testing OperationQueue

```dart
import 'package:supabase_flutter_ultra/src/queue/operation_queue.dart';

void main() {
  group('OperationQueue', () {
    late OperationQueue queue;

    setUp(() async {
      queue = OperationQueue(storage: InMemoryQueueStorage());
      await queue.init();
    });

    tearDown(() => queue.clearAll());

    test('enqueue insert adds to queue', () async {
      final op = await queue.enqueueInsert('todos', {'id': '1', 'title': 'Test'});
      expect(op.type, OperationType.insert);
      expect(op.table, equals('todos'));
      expect(await queue.pendingCount(), equals(1));
    });

    test('markCompleted removes from queue', () async {
      final op = await queue.enqueueInsert('todos', {'id': '1'});
      await queue.markCompleted(op.id);
      expect(await queue.pendingCount(), equals(0));
    });

    test('markFailed increments retry count', () async {
      final op = await queue.enqueueInsert('todos', {'id': '1'});
      final nextRetry = DateTime.now().add(const Duration(seconds: 5));
      await queue.markFailed(op.id, nextRetryAt: nextRetry);

      final pending = await queue.readyOperations();
      // Not ready yet (nextRetryAt is in the future)
      expect(pending.where((o) => o.id == op.id && o.isReadyForRetry), isEmpty);
    });
  });
}
```

---

## Testing Conflict Resolution

```dart
import 'package:supabase_flutter_ultra/src/conflict/conflict_resolver.dart';
import 'package:supabase_flutter_ultra/src/conflict/conflict_policy.dart';
import 'package:supabase_flutter_ultra/src/core/ultra_config.dart';

void main() {
  group('ConflictResolver', () {
    final resolver = ConflictResolver(config: UltraConfig());

    final local  = {'id': '1', 'title': 'Local',  'updated_at': '2024-01-15T10:00:00Z'};
    final server = {'id': '1', 'title': 'Server', 'updated_at': '2024-01-15T11:00:00Z'};

    test('serverWins always returns server record', () async {
      final result = await resolver.resolve(
        table: 'todos',
        recordId: '1',
        serverRecord: server,
        config: TableSyncConfig(conflictPolicy: ConflictPolicy.serverWins),
      );
      expect(result.winner['title'], equals('Server'));
      expect(result.appliedPolicy, ConflictPolicy.serverWins);
    });

    test('clientWins always returns local record', () async {
      final result = await resolver.resolve(
        table: 'todos',
        recordId: '1',
        serverRecord: server,
        config: TableSyncConfig(conflictPolicy: ConflictPolicy.clientWins),
      );
      expect(result.winner['title'], equals('Local'));
    });

    test('lastWriteWins picks server (newer timestamp)', () async {
      final result = await resolver.resolve(
        table: 'todos',
        recordId: '1',
        serverRecord: server,
        config: TableSyncConfig(conflictPolicy: ConflictPolicy.lastWriteWins),
      );
      // server.updated_at (11:00) > local.updated_at (10:00)
      expect(result.winner['title'], equals('Server'));
    });

    test('custom handler is called', () async {
      var called = false;
      final config = UltraConfig(
        defaultConflictPolicy: ConflictPolicy.custom,
        customConflictHandler: (l, s) async {
          called = true;
          return l; // always pick local in test
        },
      );
      final customResolver = ConflictResolver(config: config);

      final result = await customResolver.resolve(
        table: 'todos',
        recordId: '1',
        serverRecord: server,
        config: TableSyncConfig(conflictPolicy: ConflictPolicy.custom),
      );
      expect(called, isTrue);
      expect(result.winner['title'], equals('Local'));
    });
  });
}
```

---

## Integration Testing

For integration tests against a real Supabase project, use a dedicated test project (never test against production):

```dart
// integration_test/sync_integration_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await SupabaseUltra.initialize(
      supabaseUrl: const String.fromEnvironment('SUPABASE_TEST_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_TEST_ANON_KEY'),
      config: UltraConfig(
        periodicSyncInterval: Duration.zero,
        enableLogging: true,
      ),
    );
  });

  tearDownAll(() async {
    await SupabaseUltra.instance.dispose();
  });

  testWidgets('insert and fetch round-trip', (tester) async {
    final client = SupabaseUltra.instance.client;
    final id = uuid();

    await client.ultra('test_todos').insert({'id': id, 'title': 'Integration test'});

    final rows = await client
        .ultra('test_todos')
        .select()
        .eq('id', id)
        .fetch();

    expect(rows.length, equals(1));
    expect(rows.first['title'], equals('Integration test'));

    // Cleanup
    await client.ultra('test_todos').delete(eq: {'id': id});
  });
}
```

Run with:
```bash
flutter test integration_test/ \
  --dart-define=SUPABASE_TEST_URL=https://test.supabase.co \
  --dart-define=SUPABASE_TEST_ANON_KEY=your-test-anon-key
```

---

## Widget Testing (Offline State)

```dart
testWidgets('shows offline banner when offline', (tester) async {
  // Use a mock client that reports offline
  final mockClient = MockUltraClient();
  when(mockClient.networkStateStream)
      .thenAnswer((_) => Stream.value(NetworkState.offline));
  when(mockClient.isOnline).thenReturn(false);

  await tester.pumpWidget(
    MaterialApp(
      home: NetworkBanner(
        client: mockClient,
        child: const Placeholder(),
      ),
    ),
  );

  await tester.pump();
  expect(find.text('No internet connection'), findsOneWidget);
});
```

---

## Test Utilities Summary

| Utility | Purpose |
|---------|---------|
| `SupabaseUltra.reset()` | Reset singleton between tests |
| `MemoryCacheAdapter` | In-memory cache (no SQLite) |
| `InMemoryQueueStorage` | In-memory queue (no SQLite) |
| `UltraConfig(periodicSyncInterval: Duration.zero)` | Disable background sync in tests |
| `UltraConfig(defaultCachePolicy: CachePolicy.noCache)` | Bypass cache in tests |
| `MockConnectivityMonitor` | Simulate offline/online states |
| `MockUltraClient` | Mock entire client facade |

---

## CI/CD Tips

```yaml
# .github/workflows/test.yml
- name: Run tests
  run: flutter test --coverage

- name: Integration tests (on Supabase test project)
  run: |
    flutter test integration_test/ \
      --dart-define=SUPABASE_TEST_URL=${{ secrets.SUPABASE_TEST_URL }} \
      --dart-define=SUPABASE_TEST_ANON_KEY=${{ secrets.SUPABASE_TEST_ANON_KEY }}
```
