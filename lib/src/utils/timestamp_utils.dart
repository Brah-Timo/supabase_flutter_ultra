/// Utility functions for timestamp parsing and comparison,
/// used throughout the sync and conflict resolution layers.
class TimestampUtils {
  const TimestampUtils._();

  /// Parses a value into a [DateTime] in UTC.
  ///
  /// Accepts [DateTime], [String] (ISO 8601), or [int]
  /// (milliseconds since epoch).
  /// Returns `null` if parsing fails.
  static DateTime? parse(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toUtc();
    if (value is int) {
      return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
    }
    if (value is String) {
      try {
        return DateTime.parse(value).toUtc();
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// Returns the more recent of [a] and [b].
  /// Returns `null` only if both are null.
  static DateTime? mostRecent(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  /// Returns `true` if [a] is strictly after [b].
  /// Null timestamps are treated as the epoch (oldest possible).
  static bool isAfter(DateTime? a, DateTime? b) {
    if (a == null) return false;
    if (b == null) return true;
    return a.isAfter(b);
  }

  /// Returns an ISO 8601 string in UTC, suitable for Supabase filters.
  static String toIso(DateTime dt) => dt.toUtc().toIso8601String();

  /// Returns `true` if [timestamp] falls within [window] of [reference].
  static bool isWithin(
    DateTime timestamp,
    DateTime reference,
    Duration window,
  ) {
    final diff = timestamp.difference(reference).abs();
    return diff <= window;
  }
}
