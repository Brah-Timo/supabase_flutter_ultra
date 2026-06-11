import 'dart:convert';
import 'package:meta/meta.dart';

/// A simple Vector Clock implementation for causal conflict detection.
///
/// Each node (device) maintains a counter. The clock is incremented on
/// every local write and merged on sync. Two clocks are concurrent if
/// neither dominates the other — indicating a true conflict.
///
/// ## Usage
/// ```dart
/// // Device A writes
/// var clockA = VectorClock({'A': 1, 'B': 0});
///
/// // Device B writes concurrently
/// var clockB = VectorClock({'A': 0, 'B': 1});
///
/// // On sync:
/// clockA.happensBefore(clockB); // false — they are concurrent!
/// ```
@immutable
class VectorClock {
  /// Maps nodeId → logical clock value.
  final Map<String, int> _clock;

  const VectorClock._(this._clock);

  factory VectorClock([Map<String, int>? initial]) =>
      VectorClock._(Map.unmodifiable(initial ?? {}));

  // ─────────────────── Operations ──────────────────────────────────────────

  /// Returns a new clock with [nodeId]'s counter incremented by 1.
  VectorClock increment(String nodeId) {
    final updated = Map<String, int>.from(_clock);
    updated[nodeId] = (updated[nodeId] ?? 0) + 1;
    return VectorClock._(Map.unmodifiable(updated));
  }

  /// Returns the component-wise maximum of this clock and [other].
  VectorClock merge(VectorClock other) {
    final merged = Map<String, int>.from(_clock);
    other._clock.forEach((node, value) {
      merged[node] = value > (merged[node] ?? 0) ? value : (merged[node] ?? 0);
    });
    return VectorClock._(Map.unmodifiable(merged));
  }

  // ─────────────────── Comparison ──────────────────────────────────────────

  /// Returns `true` if every component of `this` is ≤ the corresponding
  /// component of [other] **and** at least one is strictly less.
  ///
  /// Meaning: all events in `this` happened before [other].
  bool happensBefore(VectorClock other) {
    bool atLeastOneLess = false;
    for (final node in {..._clock.keys, ...other._clock.keys}) {
      final a = _clock[node] ?? 0;
      final b = other._clock[node] ?? 0;
      if (a > b) return false; // this is NOT before other
      if (a < b) atLeastOneLess = true;
    }
    return atLeastOneLess;
  }

  /// Returns `true` if neither clock happens-before the other.
  /// This indicates a **concurrent write conflict**.
  bool isConcurrentWith(VectorClock other) =>
      !happensBefore(other) && !other.happensBefore(this);

  bool isEqualTo(VectorClock other) =>
      !happensBefore(other) && !other.happensBefore(this) && !isConcurrentWith(other);

  // ─────────────────── Accessors ───────────────────────────────────────────

  int valueFor(String nodeId) => _clock[nodeId] ?? 0;

  Map<String, int> toMap() => Map.unmodifiable(_clock);

  // ─────────────────── Serialization ───────────────────────────────────────

  String toJson() => jsonEncode(_clock);

  factory VectorClock.fromJson(String json) {
    final map = jsonDecode(json) as Map<String, dynamic>;
    return VectorClock(map.map((k, v) => MapEntry(k, v as int)));
  }

  @override
  String toString() => 'VectorClock($_clock)';

  @override
  bool operator ==(Object other) =>
      other is VectorClock && toJson() == other.toJson();

  @override
  int get hashCode => toJson().hashCode;
}
