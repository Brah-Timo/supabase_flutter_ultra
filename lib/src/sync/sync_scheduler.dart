import 'dart:async';
import 'package:logging/logging.dart';
import 'sync_engine.dart';

final _logger = Logger('supabase.ultra.sync.scheduler');

/// Periodically triggers a sync cycle via [SyncEngine].
///
/// Activated after initialization when [UltraConfig.periodicSyncInterval]
/// is non-zero. Pauses automatically when the device goes offline and
/// resumes on reconnect.
class SyncScheduler {
  final SyncEngine _syncEngine;
  final Duration interval;

  Timer? _timer;
  bool _paused = false;
  int _cycleCount = 0;

  SyncScheduler({
    required SyncEngine syncEngine,
    required this.interval,
  }) : _syncEngine = syncEngine;

  /// Starts the periodic scheduler.
  ///
  /// No-op if [interval] is [Duration.zero].
  void start() {
    if (interval == Duration.zero) {
      _logger.fine('Periodic sync disabled (interval = 0)');
      return;
    }

    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => _onTick());
    _logger.fine('Sync scheduler started (interval: $interval)');
  }

  /// Pauses the scheduler (e.g. when going offline).
  void pause() {
    _paused = true;
    _logger.fine('Sync scheduler paused');
  }

  /// Resumes the scheduler (e.g. on reconnect).
  void resume() {
    _paused = false;
    _logger.fine('Sync scheduler resumed');
  }

  /// Stops and cancels the timer permanently.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _logger.fine('Sync scheduler stopped');
  }

  bool get isRunning => _timer != null && !_paused;
  int get cycleCount => _cycleCount;

  Future<void> _onTick() async {
    if (_paused) return;

    _cycleCount++;
    _logger.fine('Periodic sync tick #$_cycleCount');

    try {
      await _syncEngine.sync();
    } catch (e) {
      _logger.warning('Periodic sync failed: $e');
    }
  }

  void dispose() => stop();
}
