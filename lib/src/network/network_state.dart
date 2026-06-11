/// The current network / reachability state of the device.
enum NetworkState {
  /// Full connectivity — Supabase endpoint is reachable.
  online,

  /// No internet connection.
  offline,

  /// Connected to a network but the Supabase endpoint is unreachable
  /// (DNS failure, firewall, server down, etc.).
  reachabilityFailed,

  /// Connected but signal is very weak or bandwidth is severely limited.
  weak,
}

extension NetworkStateX on NetworkState {
  bool get isOnline => this == NetworkState.online || this == NetworkState.weak;
  bool get isOffline => !isOnline;
  bool get isFullyOnline => this == NetworkState.online;

  String get label {
    switch (this) {
      case NetworkState.online:
        return 'Online';
      case NetworkState.offline:
        return 'Offline';
      case NetworkState.reachabilityFailed:
        return 'Endpoint Unreachable';
      case NetworkState.weak:
        return 'Weak Connection';
    }
  }
}
