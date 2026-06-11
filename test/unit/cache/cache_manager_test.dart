import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/cache/adapters/memory_cache_adapter.dart';
import 'package:supabase_flutter_ultra/src/cache/cache_manager.dart';
import 'package:supabase_flutter_ultra/src/cache/cache_policy.dart';

void main() {
  late CacheManager manager;
  late MemoryCacheAdapter adapter;

  setUp(() {
    adapter = MemoryCacheAdapter();
    manager = CacheManager(storage: adapter);
  });

  group('CacheManager', () {
    const policy = CachePolicy(maxAge: Duration(minutes: 5), maxEntries: 10);

    test('returns null on cache miss', () async {
      final result = await manager.get('todos:missing', policy);
      expect(result, isNull);
    });

    test('stores and retrieves data', () async {
      final data = [
        {'id': '1', 'title': 'Buy milk'},
      ];
      await manager.set('todos:all', data, policy);
      final result = await manager.get('todos:all', policy);
      expect(result, equals(data));
    });

    test('returns null for expired entries', () async {
      final expiredPolicy = CachePolicy(
        maxAge: Duration(milliseconds: 1),
        maxEntries: 10,
      );
      await manager.set('todos:exp', [
        {'id': '1'}
      ], expiredPolicy);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final result = await manager.get('todos:exp', expiredPolicy);
      expect(result, isNull);
    });

    test('buildCacheKey is deterministic regardless of filter order', () {
      final key1 = manager.buildCacheKey(
        'todos',
        filters: {'done': false, 'user_id': '123'},
        limit: 50,
      );
      final key2 = manager.buildCacheKey(
        'todos',
        filters: {'user_id': '123', 'done': false},
        limit: 50,
      );
      expect(key1, equals(key2));
    });

    test('invalidateTable removes all entries for table', () async {
      await manager.set('todos:all', [
        {'id': '1'}
      ], policy);
      await manager.set('todos:done=true', [
        {'id': '2'}
      ], policy);
      await manager.set('users:all', [
        {'id': 'u1'}
      ], policy);

      await manager.invalidateTable('todos');

      expect(await manager.get('todos:all', policy), isNull);
      expect(await manager.get('todos:done=true', policy), isNull);
      expect(
        await manager.get('users:all', policy),
        isNotNull,
        reason: 'users table should NOT be cleared',
      );
    });

    test('optimistic insert adds row to cached results', () async {
      await manager.set('todos:all', [
        {'id': '1', 'title': 'Existing'}
      ], policy);

      await manager.applyOptimisticUpdate(
        table: 'todos',
        primaryKey: 'id',
        id: '2',
        updates: {'id': '2', 'title': 'New Todo'},
        operationType: 'insert',
      );

      final result = await manager.get('todos:all', policy);
      expect(result?.length, equals(2));
      expect(result?.last['id'], equals('2'));
    });

    test('optimistic update modifies existing row', () async {
      await manager.set('todos:all', [
        {'id': '1', 'title': 'Old', 'done': false}
      ], policy);

      await manager.applyOptimisticUpdate(
        table: 'todos',
        primaryKey: 'id',
        id: '1',
        updates: {'done': true},
        operationType: 'update',
      );

      final result = await manager.get('todos:all', policy);
      expect(result?.first['done'], isTrue);
      expect(result?.first['title'], equals('Old'));
    });

    test('optimistic delete removes row from results', () async {
      await manager.set('todos:all', [
        {'id': '1', 'title': 'A'},
        {'id': '2', 'title': 'B'},
      ], policy);

      await manager.applyOptimisticUpdate(
        table: 'todos',
        primaryKey: 'id',
        id: '1',
        updates: {'id': '1'},
        operationType: 'delete',
      );

      final result = await manager.get('todos:all', policy);
      expect(result?.length, equals(1));
      expect(result?.first['id'], equals('2'));
    });

    test('clearAll removes everything', () async {
      await manager.set('todos:all', [
        {'id': '1'}
      ], policy);
      await manager.clearAll();
      expect(adapter.debugStore.isEmpty, isTrue);
    });
  });
}
