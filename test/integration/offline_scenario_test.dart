import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/cache/adapters/memory_cache_adapter.dart';
import 'package:supabase_flutter_ultra/src/cache/cache_manager.dart';
import 'package:supabase_flutter_ultra/src/cache/cache_policy.dart';
import 'package:supabase_flutter_ultra/src/queue/operation_queue.dart';
import 'package:supabase_flutter_ultra/src/queue/operation_type.dart';
import 'package:supabase_flutter_ultra/src/queue/queue_persistence.dart';

/// Integration test: simulates full offline write + cache read cycle.
///
/// This test does NOT require a live Supabase connection.
void main() {
  late CacheManager cacheManager;
  late OperationQueue operationQueue;

  setUp(() async {
    cacheManager = CacheManager(storage: MemoryCacheAdapter());
    operationQueue = OperationQueue(
      persistence: QueuePersistence(db: null),
      maxSize: 100,
    );
    await operationQueue.init();
  });

  tearDown(() async => operationQueue.dispose());

  group('Offline Scenario', () {
    const policy = CachePolicy(
      maxAge: Duration(hours: 1),
      strategy: CacheStrategy.cacheFirstThenNetwork,
    );

    test('cached data is available when offline', () async {
      // Pre-populate cache (simulating a previous online fetch)
      final todos = [
        {'id': '1', 'title': 'Buy milk', 'done': false},
        {'id': '2', 'title': 'Walk dog', 'done': false},
      ];
      await cacheManager.set('todos:all', todos, policy);

      // Simulate going offline — read should return cache
      final result = await cacheManager.get('todos:all', policy);
      expect(result, isNotNull);
      expect(result!.length, equals(2));
    });

    test('offline insert is queued and optimistically shown in cache', () async {
      // Seed cache
      await cacheManager.set('todos:all', [
        {'id': '1', 'title': 'Existing'}
      ], policy);

      // Simulate offline insert
      final newTodo = {'id': '99', 'title': 'Offline Todo', 'done': false};
      await operationQueue.enqueueInsert(table: 'todos', data: newTodo);

      // Apply optimistic update to cache
      await cacheManager.applyOptimisticUpdate(
        table: 'todos',
        primaryKey: 'id',
        id: '99',
        updates: newTodo,
        operationType: 'insert',
      );

      // Verify cache shows new item
      final result = await cacheManager.get('todos:all', policy);
      expect(result?.length, equals(2));
      expect(result?.any((r) => r['id'] == '99'), isTrue);

      // Verify queue has 1 pending operation
      expect(await operationQueue.pendingCount(), equals(1));
      expect(
        operationQueue.all.first.type,
        equals(OperationType.insert),
      );
    });

    test('offline update modifies cache and queues operation', () async {
      await cacheManager.set('todos:all', [
        {'id': '1', 'title': 'Buy milk', 'done': false}
      ], policy);

      // Simulate offline update
      await operationQueue.enqueueUpdate(
        table: 'todos',
        data: {'id': '1', 'done': true},
      );

      await cacheManager.applyOptimisticUpdate(
        table: 'todos',
        primaryKey: 'id',
        id: '1',
        updates: {'done': true},
        operationType: 'update',
      );

      final result = await cacheManager.get('todos:all', policy);
      expect(result?.first['done'], isTrue);
      expect(await operationQueue.pendingCount(), equals(1));
    });

    test('offline delete removes from cache and queues operation', () async {
      await cacheManager.set('todos:all', [
        {'id': '1', 'title': 'A'},
        {'id': '2', 'title': 'B'},
      ], policy);

      await operationQueue.enqueueDelete(table: 'todos', id: '1');

      await cacheManager.applyOptimisticUpdate(
        table: 'todos',
        primaryKey: 'id',
        id: '1',
        updates: {'id': '1'},
        operationType: 'delete',
      );

      final result = await cacheManager.get('todos:all', policy);
      expect(result?.length, equals(1));
      expect(result?.first['id'], equals('2'));
    });

    test('queue drains after reconnect (simulated)', () async {
      // Enqueue 3 operations while offline
      await operationQueue.enqueueInsert(table: 'todos', data: {'id': 'a'});
      await operationQueue.enqueueInsert(table: 'todos', data: {'id': 'b'});
      await operationQueue.enqueueInsert(table: 'todos', data: {'id': 'c'});

      expect(await operationQueue.pendingCount(), equals(3));

      // Simulate successful replay
      final ops = operationQueue.readyOperations();
      for (final op in ops) {
        await operationQueue.markCompleted(op.id);
      }

      expect(await operationQueue.pendingCount(), equals(0));
    });
  });
}
