import 'dart:async';
import 'package:logging/logging.dart';
import 'cache_entry.dart';
import 'cache_policy.dart';
import 'cache_storage.dart';
import 'eviction/lru_eviction.dart';

final _logger = Logger('supabase.ultra.cache');

/// Orchestrates all cache operations: read, write, optimistic update,
/// invalidation, and LRU / TTL eviction.
///
/// Depends on a [CacheStorage] backend — use [SqliteCacheAdapter] for
/// persistence or [MemoryCacheAdapter] for tests and web.
class CacheManager {
  final CacheStorage _storage;
  final LruEviction _lruEviction;

  CacheManager({required CacheStorage storage})
      : _storage = storage,
        _lruEviction = LruEviction();

  // ─────────────────── Key Building ────────────────────────────────────────

  /// Builds a deterministic, URL-safe cache key from query parameters.
  ///
  /// Example:
  /// `"todos:done=false:limit=50:order=created_at.asc:select=id,title,done"`
  String buildCacheKey(
    String table, {
    Map<String, dynamic> filters = const {},
    String? select,
    int? limit,
    String? orderBy,
    String? rangeStart,
    String? rangeEnd,
  }) {
    final parts = <String>[table];

    // Sort filters for determinism
    final sortedFilters = Map.fromEntries(
      filters.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    sortedFilters.forEach((k, v) => parts.add('$k=$v'));

    if (select != null && select.isNotEmpty) parts.add('select=$select');
    if (orderBy != null) parts.add('order=$orderBy');
    if (limit != null) parts.add('limit=$limit');
    if (rangeStart != null) parts.add('range=$rangeStart-${rangeEnd ?? ''}');

    return parts.join(':');
  }

  // ─────────────────── Read ─────────────────────────────────────────────────

  /// Returns cached data for [cacheKey] if it exists and is within [policy].
  ///
  /// Returns `null` if the entry is missing or expired.
  Future<List<Map<String, dynamic>>?> get(
    String cacheKey,
    CachePolicy policy,
  ) async {
    if (policy.isNetworkOnly) return null;

    final entry = await _storage.read(cacheKey);
    if (entry == null) {
      _logger.finest('Cache miss: $cacheKey');
      return null;
    }

    if (entry.isExpired) {
      _logger.fine('Cache expired: $cacheKey (age: ${entry.age})');
      await _storage.delete(cacheKey);
      _lruEviction.remove(cacheKey);
      return null;
    }

    _lruEviction.recordAccess(cacheKey);
    _logger.finest('Cache hit: $cacheKey (${entry.data.length} rows)');
    return entry.data;
  }

  // ─────────────────── Write ────────────────────────────────────────────────

  /// Stores query result [data] under [cacheKey] according to [policy].
  Future<void> set(
    String cacheKey,
    List<Map<String, dynamic>> data,
    CachePolicy policy,
  ) async {
    if (policy.isNetworkOnly) return;

    final entry = CacheEntry(
      key: cacheKey,
      data: data,
      cachedAt: DateTime.now(),
      expiresAt: DateTime.now().add(policy.maxAge),
    );

    await _storage.write(entry);
    _lruEviction.recordAccess(cacheKey);
    _logger.finest('Cache set: $cacheKey (${data.length} rows)');

    // Enforce max-entries via LRU eviction
    final total = await _storage.count();
    if (total > policy.maxEntries) {
      final excess = total - policy.maxEntries;
      final toEvict = _lruEviction.evict(excess);
      await Future.wait(toEvict.map(_storage.delete));
      _logger.fine('LRU eviction: removed ${toEvict.length} entries');
    }
  }

  // ─────────────────── Optimistic Updates ──────────────────────────────────

  /// Applies an optimistic mutation to every cached query result for [table].
  ///
  /// This makes the UI reflect changes instantly before the server confirms
  /// the write. If the write later fails, call [revertOptimisticUpdate] to
  /// restore the previous state.
  ///
  /// - [operationType]: `'insert'` | `'update'` | `'delete'`
  /// - [id]: the primary key value of the affected row
  /// - [updates]: the field values to apply (for insert / update)
  Future<void> applyOptimisticUpdate({
    required String table,
    required String primaryKey,
    required dynamic id,
    required Map<String, dynamic> updates,
    required String operationType,
  }) async {
    final keys = await _storage.keysForTable(table);
    _logger.fine(
        'Optimistic $operationType on $table[$id] — '
        'patching ${keys.length} cache entries');

    for (final key in keys) {
      final entry = await _storage.read(key);
      if (entry == null) continue;

      List<Map<String, dynamic>> newData;

      switch (operationType) {
        case 'insert':
          newData = [...entry.data, updates];
          break;
        case 'update':
          newData = entry.data.map((row) {
            if (row[primaryKey] == id) return {...row, ...updates};
            return row;
          }).toList();
          break;
        case 'delete':
          newData =
              entry.data.where((row) => row[primaryKey] != id).toList();
          break;
        default:
          _logger.warning('Unknown operationType: $operationType');
          continue;
      }

      await _storage.write(entry.copyWith(data: newData));
    }
  }

  /// Reverts an optimistic update by restoring [previousData] to [cacheKey].
  ///
  /// Call this when a queued operation fails permanently after all retries.
  Future<void> revertOptimisticUpdate(
    String cacheKey,
    List<Map<String, dynamic>> previousData,
  ) async {
    final entry = await _storage.read(cacheKey);
    if (entry == null) return;
    await _storage.write(entry.copyWith(data: previousData));
    _logger.fine('Reverted optimistic update for: $cacheKey');
  }

  // ─────────────────── Invalidation ────────────────────────────────────────

  /// Deletes all cached entries for [table].
  ///
  /// Useful after a confirmed write to ensure subsequent reads
  /// fetch fresh data from the server.
  Future<void> invalidateTable(String table) async {
    final keys = await _storage.keysForTable(table);
    await Future.wait(keys.map(_storage.delete));
    for (final k in keys) {
      _lruEviction.remove(k);
    }
    _logger.fine('Invalidated $table (${keys.length} entries cleared)');
  }

  /// Deletes a single cache entry by its exact [cacheKey].
  Future<void> invalidateKey(String cacheKey) async {
    await _storage.delete(cacheKey);
    _lruEviction.remove(cacheKey);
  }

  /// Removes all entries. Typically called on sign-out.
  Future<void> clearAll() async {
    await _storage.clearAll();
    _lruEviction.clear();
    _logger.fine('Cache cleared');
  }

  // ─────────────────── Diagnostics ─────────────────────────────────────────

  /// Total number of entries currently in the cache.
  Future<int> get entryCount => _storage.count();

  /// Disposes the underlying storage.
  Future<void> dispose() => _storage.dispose();
}
