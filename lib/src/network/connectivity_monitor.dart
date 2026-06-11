import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:logging/logging.dart';
import 'package:rxdart/rxdart.dart';
import 'network_state.dart';
import 'reachability_checker.dart';

final _logger = Logger('supabase.ultra.connectivity');

/// Monitors network connectivity and emits [NetworkState] changes.
///
/// Combines [connectivity_plus] (interface-level) with an optional
/// [ReachabilityChecker] (endpoint-level) for accurate online detection.
///
/// ## Streams
/// - [stateStream] — all state changes including weak/reachability failures.
/// - [isOnlineStream] — simplified `bool` stream.
/// - [onReconnect] — fires once every time the device goes online.
class ConnectivityMonitor {
  final ReachabilityChecker _reachabilityChecker;
  final Connectivity _connectivity;

  final BehaviorSubject<NetworkState> _stateSubject;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  bool _initialised = false;

  ConnectivityMonitor({required String supabaseUrl})
      : _reachabilityChecker =
            ReachabilityChecker(supabaseUrl: supabaseUrl),
        _connectivity = Connectivity(),
        _stateSubject = BehaviorSubject.seeded(NetworkState.online);

  // ─────────────────── Lifecycle ────────────────────────────────────────────

  Future<void> init() async {
    if (_initialised) return;

    // Initial check
    final initial = await _connectivity.checkConnectivity();
    _updateState(initial);

    // Subscribe to changes
    _connectivitySub =
        _connectivity.onConnectivityChanged.listen(_updateState);

    _initialised = true;
    _logger.fine('ConnectivityMonitor ready (state: ${_stateSubject.value})');
  }

  void _updateState(List<ConnectivityResult> results) {
    final hasNetwork = results.any((r) => r != ConnectivityResult.none);

    if (!hasNetwork) {
      _logger.fine('Network lost → offline');
      _stateSubject.add(NetworkState.offline);
      return;
    }

    // We have a network interface — emit online optimistically,
    // then verify endpoint reachability asynchronously.
    final previous = _stateSubject.value;
    _stateSubject.add(NetworkState.online);

    if (previous.isOffline) {
      _logger.fine('Network restored → checking endpoint reachability…');
      // Verify asynchronously — don't block the stream
      _verifyEndpoint();
    }
  }

  Future<void> _verifyEndpoint() async {
    try {
      final reachable = await _reachabilityChecker.check();
      if (!reachable && _stateSubject.value.isOnline) {
        _logger.warning('Supabase endpoint unreachable → reachabilityFailed');
        _stateSubject.add(NetworkState.reachabilityFailed);
      }
    } catch (e) {
      _logger.fine('Endpoint check error: $e');
    }
  }

  // ─────────────────── Streams ─────────────────────────────────────────────

  /// Stream of [NetworkState] updates.
  Stream<NetworkState> get stateStream => _stateSubject.stream.distinct();

  /// Simplified `bool` stream — `true` when online.
  Stream<bool> get isOnlineStream =>
      stateStream.map((s) => s.isOnline).distinct();

  /// Fires once every time the device transitions from offline → online.
  Stream<void> get onReconnect => stateStream
      .pairwise()
      .where((pair) => pair.first.isOffline && pair.last.isOnline)
      .map((_) => null);

  // ─────────────────── Synchronous accessors ────────────────────────────────

  /// Current network state (snapshot).
  NetworkState get state => _stateSubject.value;

  /// Whether the device is currently considered online.
  bool get isOnline => _stateSubject.value.isOnline;

  // ─────────────────── Lifecycle ────────────────────────────────────────────

  Future<void> dispose() async {
    await _connectivitySub?.cancel();
    await _stateSubject.close();
  }
}
