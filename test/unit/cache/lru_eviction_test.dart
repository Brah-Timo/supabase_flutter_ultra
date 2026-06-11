import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/cache/eviction/lru_eviction.dart';

void main() {
  group('LruEviction', () {
    late LruEviction lru;

    setUp(() => lru = LruEviction());

    test('tracks access order correctly', () {
      lru.recordAccess('a');
      lru.recordAccess('b');
      lru.recordAccess('c');
      lru.recordAccess('a'); // re-access a → should no longer be LRU

      final evicted = lru.evict(1);
      expect(evicted, equals(['b'])); // b is now the least recently used
    });

    test('evict returns empty list when count is 0', () {
      lru.recordAccess('x');
      expect(lru.evict(0), isEmpty);
    });

    test('evict returns empty list when tracker is empty', () {
      expect(lru.evict(5), isEmpty);
    });

    test('evict removes evicted keys from the tracker', () {
      lru.recordAccess('a');
      lru.recordAccess('b');
      lru.evict(1);
      expect(lru.length, equals(1));
    });

    test('remove deletes a key from tracking', () {
      lru.recordAccess('a');
      lru.recordAccess('b');
      lru.remove('a');
      expect(lru.length, equals(1));
    });

    test('clear removes all entries', () {
      lru.recordAccess('a');
      lru.recordAccess('b');
      lru.clear();
      expect(lru.length, equals(0));
    });
  });
}
