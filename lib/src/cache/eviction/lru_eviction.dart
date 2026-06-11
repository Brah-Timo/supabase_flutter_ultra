import 'dart:collection';

/// Least-Recently-Used eviction tracker.
///
/// Maintains an ordered map of key → last-access-time.
/// When the cache exceeds its [maxEntries] limit, [evict] returns
/// the keys that should be deleted (oldest accesses first).
///
/// This implementation operates entirely in memory — the SQLite adapter
/// stores `accessed_at` independently and queries it directly for
/// persistent LRU ordering.
class LruEviction {
  // LinkedHashMap preserves insertion order, which we exploit here
  // by always removing and re-inserting on access.
  final LinkedHashMap<String, DateTime> _accessMap =
      LinkedHashMap<String, DateTime>();

  /// Records that [key] was accessed right now.
  void recordAccess(String key) {
    _accessMap.remove(key); // Remove old position
    _accessMap[key] = DateTime.now(); // Re-insert at end (most recent)
  }

  /// Removes [key] from the tracker (e.g. after deletion).
  void remove(String key) => _accessMap.remove(key);

  /// Returns a list of [count] keys that should be evicted (oldest first).
  ///
  /// Does NOT delete them — the caller must delete from [CacheStorage].
  List<String> evict(int count) {
    if (count <= 0 || _accessMap.isEmpty) return const [];

    final toEvict = <String>[];
    final it = _accessMap.keys.iterator;
    var evicted = 0;

    while (it.moveNext() && evicted < count) {
      toEvict.add(it.current);
      evicted++;
    }

    // Remove evicted keys from the tracker
    for (final key in toEvict) {
      _accessMap.remove(key);
    }

    return toEvict;
  }

  /// Number of entries currently tracked.
  int get length => _accessMap.length;

  /// Clears all tracking data.
  void clear() => _accessMap.clear();
}
