import 'package:meta/meta.dart';

/// Defines the read strategy when both network and cache are available.
enum CacheStrategy {
  /// Try network first. On failure, return cached data if present.
  /// Best for data that must be fresh when online.
  networkFirstWithFallback,

  /// Return cached data immediately, then refresh from network in background.
  /// The caller receives a Stream or the first cached response instantly.
  /// Best for fast UI and tolerable staleness.
  cacheFirstThenNetwork,

  /// Return cached data if still within [maxAge], otherwise fetch from network.
  /// Balances freshness and speed.
  cacheIfFreshElseNetwork,

  /// Never hit the network. Serve stale cache or throw [CacheExpiredException].
  /// Use for fully offline / airplane-mode scenarios.
  cacheOnly,

  /// Always fetch from network. Never read or write cache.
  /// Equivalent to using [SupabaseClient] directly.
  networkOnly,
}

/// Configures caching behaviour for read queries.
@immutable
class CachePolicy {
  /// How long a cached entry is considered valid.
  final Duration maxAge;

  /// Maximum number of distinct cache entries this policy allows.
  /// Oldest (LRU) entries are evicted when exceeded.
  final int maxEntries;

  /// The read strategy used when the device is online.
  final CacheStrategy strategy;

  const CachePolicy({
    required this.maxAge,
    this.maxEntries = 500,
    this.strategy = CacheStrategy.networkFirstWithFallback,
  });

  // ─────────────────── Named presets ───────────────────────────────────────

  /// 24-hour TTL, 2000 entries, cache-first.
  /// For data that changes infrequently (e.g. user profiles, settings).
  static const aggressive = CachePolicy(
    maxAge: Duration(hours: 24),
    maxEntries: 2000,
    strategy: CacheStrategy.cacheFirstThenNetwork,
  );

  /// 5-minute TTL, 100 entries, network-first.
  /// For frequently changing data (e.g. live feed, prices).
  static const conservative = CachePolicy(
    maxAge: Duration(minutes: 5),
    maxEntries: 100,
    strategy: CacheStrategy.networkFirstWithFallback,
  );

  /// 1-year TTL, 10 000 entries, cache-only.
  /// For pure offline scenarios.
  static const offlineOnly = CachePolicy(
    maxAge: Duration(days: 365),
    maxEntries: 10000,
    strategy: CacheStrategy.cacheOnly,
  );

  /// Bypasses cache entirely — delegates straight to Supabase.
  static const noCache = CachePolicy(
    maxAge: Duration.zero,
    maxEntries: 0,
    strategy: CacheStrategy.networkOnly,
  );

  bool get isNetworkOnly => strategy == CacheStrategy.networkOnly;

  CachePolicy copyWith({
    Duration? maxAge,
    int? maxEntries,
    CacheStrategy? strategy,
  }) =>
      CachePolicy(
        maxAge: maxAge ?? this.maxAge,
        maxEntries: maxEntries ?? this.maxEntries,
        strategy: strategy ?? this.strategy,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CachePolicy &&
          maxAge == other.maxAge &&
          maxEntries == other.maxEntries &&
          strategy == other.strategy;

  @override
  int get hashCode => Object.hash(maxAge, maxEntries, strategy);
}
