import '../cache_entry.dart';
import '../cache_storage.dart';

/// In-memory [CacheStorage] implementation.
///
/// All data is lost when the app process ends.
/// Suitable for:
/// - Web builds (no SQLite)
/// - Unit and widget tests (fast, no I/O)
/// - Temporary caching during a single session
class MemoryCacheAdapter implements CacheStorage {
  final Map<String, CacheEntry> _store = {};

  // Access-time tracking for LRU eviction
  final Map<String, DateTime> _accessTimes = {};

  @override
  Future<CacheEntry?> read(String key) async {
    final entry = _store[key];
    if (entry != null) {
      _accessTimes[key] = DateTime.now();
    }
    return entry;
  }

  @override
  Future<void> write(CacheEntry entry) async {
    _store[entry.key] = entry;
    _accessTimes[entry.key] = DateTime.now();
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
    _accessTimes.remove(key);
  }

  @override
  Future<List<String>> keysForTable(String table) async {
    return _store.keys
        .where((k) => k.startsWith('$table:'))
        .toList(growable: false);
  }

  @override
  Future<int> count() async => _store.length;

  @override
  Future<void> clearAll() async {
    _store.clear();
    _accessTimes.clear();
  }

  @override
  Future<void> dispose() async {
    _store.clear();
    _accessTimes.clear();
  }

  /// Returns the [n] least-recently-accessed keys (for LRU eviction).
  List<String> lruKeys(int n) {
    final sorted = _accessTimes.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return sorted.take(n).map((e) => e.key).toList();
  }

  /// Visible for testing.
  Map<String, CacheEntry> get debugStore => Map.unmodifiable(_store);
}
