import 'package:logging/logging.dart';
import '../cache/cache_manager.dart';
import '../cache/cache_policy.dart';
import '../network/connectivity_monitor.dart';

final _logger = Logger('supabase.ultra.query.interceptor');

/// Intercepts read queries and applies the cache strategy.
///
/// Encapsulates the read decision logic for all [CacheStrategy] variants
/// so it stays out of [UltraQueryBuilder] which handles the public API.
class QueryInterceptor {
  final CacheManager _cacheManager;
  final ConnectivityMonitor _connectivityMonitor;

  const QueryInterceptor({
    required CacheManager cacheManager,
    required ConnectivityMonitor connectivityMonitor,
  })  : _cacheManager = cacheManager,
        _connectivityMonitor = connectivityMonitor;

  /// Executes a read query according to [policy].
  ///
  /// [cacheKey]       — deterministic key for this query.
  /// [networkFetcher] — async function that calls Supabase and returns rows.
  /// [policy]         — the [CachePolicy] to apply.
  Future<List<Map<String, dynamic>>> intercept({
    required String cacheKey,
    required Future<List<Map<String, dynamic>>> Function() networkFetcher,
    required CachePolicy policy,
  }) async {
    switch (policy.strategy) {
      case CacheStrategy.networkOnly:
        return _fetchAndCache(cacheKey, networkFetcher, policy);

      case CacheStrategy.cacheOnly:
        return _cacheOnly(cacheKey, policy);

      case CacheStrategy.networkFirstWithFallback:
        return _networkFirstWithFallback(cacheKey, networkFetcher, policy);

      case CacheStrategy.cacheFirstThenNetwork:
        return _cacheFirstThenNetwork(cacheKey, networkFetcher, policy);

      case CacheStrategy.cacheIfFreshElseNetwork:
        return _cacheIfFreshElseNetwork(cacheKey, networkFetcher, policy);
    }
  }

  // ─────────────────── Strategies ───────────────────────────────────────────

  Future<List<Map<String, dynamic>>> _fetchAndCache(
    String key,
    Future<List<Map<String, dynamic>>> Function() fetcher,
    CachePolicy policy,
  ) async {
    final data = await fetcher();
    await _cacheManager.set(key, data, policy);
    return data;
  }

  Future<List<Map<String, dynamic>>> _cacheOnly(
    String key,
    CachePolicy policy,
  ) async {
    final cached = await _cacheManager.get(key, policy);
    if (cached != null) return cached;

    if (!_connectivityMonitor.isOnline) {
      _logger.warning('CacheOnly: no cached data and offline for $key');
      return const []; // empty — callers may check isOnline separately
    }

    // Shouldn't normally happen with cacheOnly; return empty
    return const [];
  }

  Future<List<Map<String, dynamic>>> _networkFirstWithFallback(
    String key,
    Future<List<Map<String, dynamic>>> Function() fetcher,
    CachePolicy policy,
  ) async {
    if (_connectivityMonitor.isOnline) {
      try {
        return await _fetchAndCache(key, fetcher, policy);
      } catch (e) {
        _logger.fine('Network fetch failed — falling back to cache: $e');
      }
    }

    final cached = await _cacheManager.get(key, policy);
    if (cached != null) return cached;

    // No network, no cache
    _logger.warning('NetworkFirstWithFallback: offline and no cache for $key');
    return const [];
  }

  Future<List<Map<String, dynamic>>> _cacheFirstThenNetwork(
    String key,
    Future<List<Map<String, dynamic>>> Function() fetcher,
    CachePolicy policy,
  ) async {
    final cached = await _cacheManager.get(key, policy);
    if (cached != null) {
      // Trigger background refresh without awaiting
      if (_connectivityMonitor.isOnline) {
        _fetchAndCache(key, fetcher, policy).catchError((Object e) {
          _logger.fine('Background refresh failed for $key: $e');
          return <Map<String, dynamic>>[];
        });
      }
      return cached;
    }

    // No cache — must hit network
    if (!_connectivityMonitor.isOnline) return const [];
    return _fetchAndCache(key, fetcher, policy);
  }

  Future<List<Map<String, dynamic>>> _cacheIfFreshElseNetwork(
    String key,
    Future<List<Map<String, dynamic>>> Function() fetcher,
    CachePolicy policy,
  ) async {
    final cached = await _cacheManager.get(key, policy);
    if (cached != null) {
      // get() already filters expired entries, so if we got data it's fresh
      return cached;
    }

    if (!_connectivityMonitor.isOnline) return const [];
    return _fetchAndCache(key, fetcher, policy);
  }
}
