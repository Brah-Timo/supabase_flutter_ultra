# Network Monitor

`supabase_flutter_ultra` monitors network connectivity at two levels: OS-reported network interface state (via `connectivity_plus`) and actual Supabase endpoint reachability (via an HTTP HEAD probe). Together these drive cache strategy decisions, queue behaviour, and sync scheduling.

---

## NetworkState

`NetworkState` is an enum representing the current connectivity status:

```dart
enum NetworkState {
  online,              // Connected + Supabase endpoint is reachable
  offline,             // No internet connection
  reachabilityFailed,  // Connected to internet but Supabase is unreachable
  weak,                // Connected but bandwidth is severely limited
}

extension NetworkStateX on NetworkState {
  bool get isOnline   => this == NetworkState.online || this == NetworkState.weak;
  bool get isOffline  => !isOnline;
  bool get isFullyOnline => this == NetworkState.online;

  String get label {
    // 'Online' | 'Offline' | 'Endpoint Unreachable' | 'Weak Connection'
  }
}
```

### State Transitions

```
App starts
    │
    ▼
Check OS connectivity (connectivity_plus)
    │
    ├── No interface → offline
    │
    └── Has interface → ReachabilityChecker.check()
              │
              ├── HTTP 200–499 → online
              │
              └── Timeout / error → reachabilityFailed
                       │
               (if signal weak) → weak
```

---

## ConnectivityMonitor

`ConnectivityMonitor` is the internal service that combines OS connectivity events with periodic reachability probes into a single `NetworkState` stream.

### API Reference

```dart
class ConnectivityMonitor {
  // Stream of all NetworkState changes
  Stream<NetworkState> get stateStream;

  // Stream of bool (true = online, false = offline)
  Stream<bool> get isOnlineStream;

  // Fires once each time the device transitions from offline → online
  Stream<void> get onReconnect;

  // Synchronous current state
  bool get isOnline;

  // Initialize and start monitoring
  Future<void> init();

  // Stop all streams and timers
  Future<void> dispose();
}
```

### Accessing from Your Code

```dart
final client = SupabaseUltra.instance.client;

// Current snapshot
print(client.isOnline); // true | false

// React to changes
client.networkStateStream.listen((state) {
  switch (state) {
    case NetworkState.online:
      print('Back online!');
    case NetworkState.offline:
      print('Went offline');
    case NetworkState.reachabilityFailed:
      print('Network up but Supabase unreachable');
    case NetworkState.weak:
      print('Weak connection — sync may be slow');
  }
});
```

### Online/Offline Stream

```dart
// Simple boolean stream
client.networkStateStream
    .map((s) => s.isOnline)
    .distinct() // only emit when state actually changes
    .listen((online) {
      if (online) {
        hideOfflineBanner();
      } else {
        showOfflineBanner();
      }
    });
```

---

## ReachabilityChecker

`ReachabilityChecker` performs an HTTP HEAD request to `{supabaseUrl}/rest/v1/` to confirm that the Supabase project is actually reachable — beyond just having a network interface.

```dart
class ReachabilityChecker {
  final String supabaseUrl;
  final Duration timeout;          // Default: 5 seconds
  final Duration checkInterval;    // Default: 30 seconds

  Future<bool> check();
}
```

### Why Reachability Matters

A device can show "Wi-Fi connected" while:
- The Supabase project is paused (free tier)
- DNS resolution fails
- A corporate firewall blocks the endpoint
- The project is under maintenance

Without reachability checking, Ultra would attempt writes and syncs destined to fail. The HEAD probe catches these cases and sets the state to `reachabilityFailed` instead of `online`.

### Configuration

```dart
UltraConfig(
  reachabilityCheckInterval: const Duration(seconds: 30), // default
  reachabilityTimeout: const Duration(seconds: 5),         // default
)
```

For battery-sensitive apps, increase the interval:

```dart
UltraConfig(
  reachabilityCheckInterval: const Duration(minutes: 2),
  reachabilityTimeout: const Duration(seconds: 10),
)
```

### Custom ReachabilityChecker

For web or environments where `dart:io` is unavailable, subclass `ReachabilityChecker` and inject it:

```dart
class WebReachabilityChecker extends ReachabilityChecker {
  WebReachabilityChecker(String url) : super(supabaseUrl: url);

  @override
  Future<bool> check() async {
    try {
      // Use package:http or fetch() on web
      final response = await http.head(Uri.parse('$supabaseUrl/rest/v1/'));
      return response.statusCode < 500;
    } catch (_) {
      return false;
    }
  }
}
```

---

## Offline Behaviour Summary

When `NetworkState` changes, Ultra subsystems react automatically:

| State | Cache | Queue | Sync | Realtime |
|-------|-------|-------|------|----------|
| `online` | Normal (network + cache) | Drains immediately | Runs on schedule | Live events delivered |
| `offline` | Cache-only reads | New writes queued | Paused | Events buffered |
| `reachabilityFailed` | Cache-only reads | New writes queued | Paused | Events buffered |
| `weak` | Cache preferred | Writes attempted | Runs (may be slow) | Live events |

---

## Network Banner Widget

```dart
class NetworkBanner extends StatelessWidget {
  const NetworkBanner({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final client = SupabaseUltra.instance.client;
    return Column(
      children: [
        StreamBuilder<NetworkState>(
          stream: client.networkStateStream,
          builder: (context, snap) {
            final state = snap.data ?? NetworkState.online;
            if (state.isOnline) return const SizedBox.shrink();

            return AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              color: state == NetworkState.reachabilityFailed
                  ? Colors.red.shade700
                  : Colors.orange.shade700,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
              child: Text(
                state == NetworkState.offline
                    ? 'No internet connection'
                    : 'Cannot reach server — working offline',
                style: const TextStyle(color: Colors.white, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            );
          },
        ),
        Expanded(child: child),
      ],
    );
  }
}
```

---

## Pending Operations Badge

Show the user how many writes are queued:

```dart
class PendingBadge extends StatelessWidget {
  const PendingBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final client = SupabaseUltra.instance.client;
    return FutureBuilder<int>(
      future: client.pendingOperationsCount,
      builder: (context, snap) {
        final count = snap.data ?? 0;
        if (count == 0) return const SizedBox.shrink();
        return Badge(
          label: Text('$count'),
          child: const Icon(Icons.cloud_upload_outlined),
        );
      },
    );
  }
}
```

---

## Testing with Simulated Network States

In widget tests, you can simulate offline states without a real network:

```dart
// See Testing guide (doc/14-testing.md) for full mock setup
final mockMonitor = MockConnectivityMonitor();
when(mockMonitor.stateStream).thenAnswer(
  (_) => Stream.value(NetworkState.offline),
);
when(mockMonitor.isOnline).thenReturn(false);
```
