import 'dart:collection';
import 'package:meta/meta.dart';

/// A single realtime event buffered while the device is offline.
@immutable
class BufferedRealtimeEvent {
  /// The channel name (usually the table name).
  final String channel;

  /// The event type: `'INSERT'`, `'UPDATE'`, `'DELETE'`.
  final String eventType;

  /// The row payload.
  final Map<String, dynamic> record;

  /// The previous row payload (for UPDATE events). Null otherwise.
  final Map<String, dynamic>? oldRecord;

  /// When the event was buffered.
  final DateTime bufferedAt;

  const BufferedRealtimeEvent({
    required this.channel,
    required this.eventType,
    required this.record,
    this.oldRecord,
    required this.bufferedAt,
  });

  @override
  String toString() =>
      'BufferedEvent($eventType on $channel at $bufferedAt)';
}

/// Stores realtime events received while offline so they can be
/// replayed to listeners once the device reconnects.
///
/// - Events older than [maxAge] are automatically dropped.
/// - If the buffer exceeds [maxEvents], the oldest events are evicted.
class EventBuffer {
  final Duration maxAge;
  final int maxEvents;

  final Queue<BufferedRealtimeEvent> _buffer = Queue();

  EventBuffer({
    this.maxAge = const Duration(minutes: 30),
    this.maxEvents = 500,
  });

  // ─────────────────── Write ────────────────────────────────────────────────

  /// Adds an event to the buffer.
  void add(BufferedRealtimeEvent event) {
    _evictStale();

    if (_buffer.length >= maxEvents) {
      _buffer.removeFirst(); // evict oldest
    }

    _buffer.addLast(event);
  }

  // ─────────────────── Read ─────────────────────────────────────────────────

  /// Returns all buffered events for a specific [channel], ordered oldest-first.
  List<BufferedRealtimeEvent> drainChannel(String channel) {
    _evictStale();
    final events = _buffer
        .where((e) => e.channel == channel)
        .toList(growable: false);
    _buffer.removeWhere((e) => e.channel == channel);
    return events;
  }

  /// Returns all buffered events ordered oldest-first and clears the buffer.
  List<BufferedRealtimeEvent> drainAll() {
    _evictStale();
    final all = _buffer.toList(growable: false);
    _buffer.clear();
    return all;
  }

  // ─────────────────── Housekeeping ────────────────────────────────────────

  void _evictStale() {
    final cutoff = DateTime.now().subtract(maxAge);
    while (_buffer.isNotEmpty && _buffer.first.bufferedAt.isBefore(cutoff)) {
      _buffer.removeFirst();
    }
  }

  void clear() => _buffer.clear();

  int get length => _buffer.length;
  bool get isEmpty => _buffer.isEmpty;
}
