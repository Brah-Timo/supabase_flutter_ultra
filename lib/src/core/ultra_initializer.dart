import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../cache/adapters/memory_cache_adapter.dart';
import '../cache/adapters/sqlite_cache_adapter.dart';
import '../cache/cache_manager.dart';
import '../network/connectivity_monitor.dart';
import '../queue/operation_queue.dart';
import '../queue/queue_persistence.dart';
import 'ultra_client.dart';
import 'ultra_config.dart';
import 'ultra_exceptions.dart';

final _logger = Logger('supabase.ultra');

// kIsWasm was added in Flutter 3.22; guard for older SDK compatibility.
const bool _kIsWasm = bool.fromEnvironment('dart.library.wasm_interop');
bool get _isWebOrWasm => kIsWeb || _kIsWasm;

/// Entry point for the supabase_flutter_ultra package.
///
/// ```dart
/// void main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///
///   await SupabaseUltra.initialize(
///     url: 'https://your-project.supabase.co',
///     anonKey: 'your-anon-key',
///   );
///
///   runApp(const MyApp());
/// }
/// ```
class SupabaseUltra {
  SupabaseUltra._();

  static SupabaseUltra? _instance;
  UltraClient? _client;

  /// The singleton [SupabaseUltra] instance.
  ///
  /// Throws [NotInitializedException] if called before [initialize].
  static SupabaseUltra get instance {
    if (_instance == null) throw const NotInitializedException();
    return _instance!;
  }

  /// The configured [UltraClient].
  ///
  /// Throws [NotInitializedException] if [initialize] has not been called.
  UltraClient get client {
    if (_client == null) throw const NotInitializedException();
    return _client!;
  }

  /// Whether [initialize] has been called successfully.
  static bool get isInitialized => _instance?._client != null;

  // ─────────────────────── Initialization ────────────────────────────────────

  /// Initializes both [Supabase] and the ultra layer.
  ///
  /// Must be called once before any use of the package, typically in [main].
  ///
  /// Parameters mirror [Supabase.initialize] so migration is painless:
  /// - [url] and [anonKey] are passed straight through.
  /// - [config] lets you tune caching, conflict resolution, and sync behaviour.
  /// - [debug] enables verbose logging.
  ///
  /// Throws [AlreadyInitializedException] if called more than once without
  /// [reset].
  static Future<SupabaseUltra> initialize({
    required String url,
    required String anonKey,
    UltraConfig config = const UltraConfig(),
    bool debug = false,
    // Forward additional Supabase options as needed
    String? realtimeClientOptions,
  }) async {
    if (_instance != null) throw const AlreadyInitializedException();

    if (debug || config.enableDebugLogging) {
      _configureLogging();
    }

    _logger.info('Initializing SupabaseUltra v0.1.0');

    // 1. Initialize original Supabase
    await Supabase.initialize(url: url, anonKey: anonKey);
    final supabaseClient = Supabase.instance.client;
    _logger.fine('Supabase client ready');

    // 2. Set up local storage path
    final dbPath = await _resolveDatabasePath();
    _logger.fine('Database path: $dbPath');

    // 3. Build cache adapter
    final cacheAdapter = _isWebOrWasm
        ? MemoryCacheAdapter()
        : await SqliteCacheAdapter.open(
            dbPath: p.join(dbPath, 'ultra_cache.db'),
          );

    final cacheManager = CacheManager(storage: cacheAdapter);
    _logger.fine('CacheManager ready');

    // 4. Build queue persistence + queue
    final queueDb = _isWebOrWasm
        ? null
        : await openDatabase(
            p.join(dbPath, 'ultra_queue.db'),
            version: 1,
            onCreate: QueuePersistence.createSchema,
          );

    final queuePersistence = QueuePersistence(db: queueDb);
    final operationQueue = OperationQueue(
      persistence: queuePersistence,
      maxSize: config.maxQueueSize,
    );
    await operationQueue.init();
    _logger.fine(
        'OperationQueue ready (${await operationQueue.pendingCount()} pending)');

    // 5. Connectivity monitor
    final connectivityMonitor = ConnectivityMonitor(supabaseUrl: url);
    await connectivityMonitor.init();
    _logger.fine('ConnectivityMonitor ready (online: ${connectivityMonitor.isOnline})');

    // 6. Wire up UltraClient
    final client = await UltraClient.create(
      supabase: supabaseClient,
      cacheManager: cacheManager,
      operationQueue: operationQueue,
      connectivityMonitor: connectivityMonitor,
      config: config,
    );
    _logger.info('UltraClient ready ✓');

    _instance = SupabaseUltra._().._client = client;
    return _instance!;
  }

  // ─────────────────────── Reset (for tests / re-init) ──────────────────────

  /// Disposes all resources and resets the singleton.
  ///
  /// Primarily useful in tests. In production, call [dispose] instead.
  static Future<void> reset() async {
    await _instance?._client?.dispose();
    _instance = null;
    _logger.info('SupabaseUltra reset');
  }

  /// Disposes all resources gracefully.
  Future<void> dispose() async {
    await _client?.dispose();
    _client = null;
    _instance = null;
    _logger.info('SupabaseUltra disposed');
  }

  // ─────────────────────── Helpers ───────────────────────────────────────────

  static Future<String> _resolveDatabasePath() async {
    if (_isWebOrWasm) return ':memory:';
    final dir = await getApplicationSupportDirectory();
    return dir.path;
  }

  static void _configureLogging() {
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((record) {
      // ignore: avoid_print
      print('[${record.level.name}] ${record.loggerName}: ${record.message}');
      if (record.error != null) {
        // ignore: avoid_print
        print('  Error: ${record.error}');
      }
    });
  }
}
