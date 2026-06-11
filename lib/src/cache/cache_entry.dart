import 'dart:convert';
import 'package:meta/meta.dart';

/// An immutable snapshot of data associated with a cache key.
@immutable
class CacheEntry {
  /// The deterministic key that identifies this query result.
  /// Format: `"table:filter1=v1:filter2=v2:select=...:limit=n"`
  final String key;

  /// The raw query result rows.
  final List<Map<String, dynamic>> data;

  /// When this entry was written to the cache.
  final DateTime cachedAt;

  /// When this entry is considered stale.
  final DateTime expiresAt;

  /// Optional ETag / version from the server for conditional requests.
  final String? etag;

  const CacheEntry({
    required this.key,
    required this.data,
    required this.cachedAt,
    required this.expiresAt,
    this.etag,
  });

  /// Whether this entry has passed its [expiresAt] timestamp.
  bool get isExpired => DateTime.now().isAfter(expiresAt);

  /// Age of the cached data at the moment of calling.
  Duration get age => DateTime.now().difference(cachedAt);

  // ─────────────────── Serialization ───────────────────────────────────────

  /// Serialises to a map suitable for SQLite storage.
  Map<String, dynamic> toMap() => {
        'key': key,
        'data': jsonEncode(data),
        'cached_at': cachedAt.toUtc().toIso8601String(),
        'expires_at': expiresAt.toUtc().toIso8601String(),
        'etag': etag,
      };

  /// Deserialises from a SQLite row map.
  factory CacheEntry.fromMap(Map<String, dynamic> map) => CacheEntry(
        key: map['key'] as String,
        data: (jsonDecode(map['data'] as String) as List<dynamic>)
            .cast<Map<String, dynamic>>(),
        cachedAt: DateTime.parse(map['cached_at'] as String).toLocal(),
        expiresAt: DateTime.parse(map['expires_at'] as String).toLocal(),
        etag: map['etag'] as String?,
      );

  CacheEntry copyWith({
    String? key,
    List<Map<String, dynamic>>? data,
    DateTime? cachedAt,
    DateTime? expiresAt,
    String? etag,
  }) =>
      CacheEntry(
        key: key ?? this.key,
        data: data ?? this.data,
        cachedAt: cachedAt ?? this.cachedAt,
        expiresAt: expiresAt ?? this.expiresAt,
        etag: etag ?? this.etag,
      );

  @override
  String toString() =>
      'CacheEntry(key: $key, rows: ${data.length}, '
      'expires: $expiresAt, expired: $isExpired)';
}
