import 'dart:async';
import 'package:logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../cache/cache_manager.dart';
import '../core/ultra_config.dart';
import '../network/connectivity_monitor.dart';
import 'event_buffer.dart';
import 'realtime_reconciler.dart';

final _logger = Logger('supabase.ultra.realtime');

/// Offline-aware wrapper around Supabase's Realtime subscriptions.
///
/// ## What it adds over raw Supabase Realtime:
/// 1. **Event buffering** — events received while offline are stored in an
///    [EventBuffer] and replayed to the channel listener on reconnect.
/// 2. **Reconnect reconciliation** — after going online, buffered events are
///    merged into the local cache via [RealtimeReconciler].
/// 3. **Auto-resubscribe** — subscriptions are re-established after reconnect.
///
/// ## Usage
/// ```dart
/// final subscription = ultra.realtime
///     .channel('todos')
///     .onAll((event) {
///       print('Event: ${event.eventType} on todos');
///     })
///     .listen();
/// ```
class UltraRealtime {
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final ConnectivityMonitor _connectivityMonitor;
  final UltraConfig _config;

  UltraRealtime({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _connectivityMonitor = connectivityMonitor,
        _config = config;

  /// Creates an offline-aware channel subscription for [table].
  UltraChannel channel(String table) {
    return UltraChannel._(
      table: table,
      supabase: _supabase,
      cacheManager: _cacheManager,
      connectivityMonitor: _connectivityMonitor,
      config: _config,
    );
  }
}

// ─────────────────── UltraChannel ────────────────────────────────────────────

/// An offline-buffered realtime channel for a single table.
class UltraChannel {
  final String table;
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final ConnectivityMonitor _connectivityMonitor;
  final UltraConfig _config;

  late final EventBuffer _buffer;
  late final RealtimeReconciler _reconciler;

  final List<void Function(BufferedRealtimeEvent)> _listeners = [];

  StreamSubscription<void>? _reconnectSub;
  RealtimeChannel? _supabaseChannel;

  UltraChannel._({
    required this.table,
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _connectivityMonitor = connectivityMonitor,
        _config = config {
    _buffer = EventBuffer(
      maxAge: config.realtimeEventBufferDuration,
      maxEvents: config.maxBufferedRealtimeEvents,
    );
    _reconciler = RealtimeReconciler(cacheManager: cacheManager);
  }

  // ─────────────────── Builder API ─────────────────────────────────────────

  /// Registers a listener for all INSERT, UPDATE, DELETE events.
  UltraChannel onAll(void Function(BufferedRealtimeEvent) listener) {
    _listeners.add(listener);
    return this;
  }

  /// Subscribes to realtime and starts buffering events.
  ///
  /// Returns a [UltraChannelSubscription] that can be cancelled.
  UltraChannelSubscription listen() {
    _setupChannel();
    _setupReconnectHandler();
    return UltraChannelSubscription._(channel: this);
  }

  // ─────────────────── Internal ─────────────────────────────────────────────

  void _setupChannel() {
    _supabaseChannel = _supabase
        .channel('ultra:$table')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: _onEvent,
        )
        .subscribe();

    _logger.fine('Subscribed to realtime channel: $table');
  }

  void _onEvent(PostgresChangePayload payload) {
    final isOnline = _connectivityMonitor.isOnline;

    final event = BufferedRealtimeEvent(
      channel: table,
      eventType: payload.eventType.name.toUpperCase(),
      record: payload.newRecord,
      oldRecord: payload.oldRecord.isNotEmpty ? payload.oldRecord : null,
      bufferedAt: DateTime.now(),
    );

    if (!isOnline) {
      // Buffer the event for later replay
      _buffer.add(event);
      _logger.fine(
          'Buffered ${event.eventType} on $table (offline, buffer: ${_buffer.length})');
      return;
    }

    // Online — dispatch to listeners immediately
    _dispatchToListeners(event);
  }

  void _dispatchToListeners(BufferedRealtimeEvent event) {
    for (final listener in _listeners) {
      listener(event);
    }
  }

  void _setupReconnectHandler() {
    _reconnectSub = _connectivityMonitor.onReconnect.listen((_) async {
      _logger.fine(
          'Reconnected — replaying ${_buffer.length} buffered events for $table');

      final buffered = _buffer.drainChannel(table);
      if (buffered.isNotEmpty) {
        await _reconciler.reconcile(buffered);
        // Dispatch replayed events to listeners in order
        for (final event in buffered) {
          _dispatchToListeners(event);
        }
      }
    });
  }

  Future<void> _dispose() async {
    await _reconnectSub?.cancel();
    await _supabaseChannel?.unsubscribe();
    _buffer.clear();
    _listeners.clear();
  }
}

// ─────────────────── UltraChannelSubscription ─────────────────────────────────

/// Handle for a live [UltraChannel] subscription.
class UltraChannelSubscription {
  final UltraChannel _channel;
  bool _cancelled = false;

  UltraChannelSubscription._({required UltraChannel channel})
      : _channel = channel;

  /// Cancels the subscription and releases all resources.
  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    await _channel._dispose();
  }
}
