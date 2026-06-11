import 'cache_entry.dart';

/// Abstract storage backend for the cache layer.
///
/// Concrete implementations:
/// - [SqliteCacheAdapter] — persists to a local SQLite database (mobile/desktop)
/// - [MemoryCacheAdapter]  — stores in a [Map] (web / tests)
abstract class CacheStorage {
  /// Reads a [CacheEntry] by its [key]. Returns `null` if not found.
  Future<CacheEntry?> read(String key);

  /// Writes a [CacheEntry]. Overwrites any existing entry with the same key.
  Future<void> write(CacheEntry entry);

  /// Deletes the entry for [key]. No-op if it does not exist.
  Future<void> delete(String key);

  /// Returns all cache keys whose prefix matches `"$table:"`.
  /// Used by [CacheManager.invalidateTable] and optimistic updates.
  Future<List<String>> keysForTable(String table);

  /// Returns the total number of entries currently stored.
  Future<int> count();

  /// Removes ALL entries. Called on sign-out or full cache wipe.
  Future<void> clearAll();

  /// Releases any underlying resources (DB connections, etc.).
  Future<void> dispose();
}
