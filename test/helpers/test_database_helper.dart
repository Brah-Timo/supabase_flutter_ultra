import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter_ultra/src/cache/adapters/memory_cache_adapter.dart';
import 'package:supabase_flutter_ultra/src/cache/cache_manager.dart';
import 'package:supabase_flutter_ultra/src/queue/operation_queue.dart';
import 'package:supabase_flutter_ultra/src/queue/queue_persistence.dart';

/// Sets up an in-memory test environment with no I/O.
class TestDatabaseHelper {
  static Future<void> initSqfliteFfi() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  /// Creates a [CacheManager] backed by a [MemoryCacheAdapter].
  static CacheManager buildCacheManager() {
    return CacheManager(storage: MemoryCacheAdapter());
  }

  /// Creates an [OperationQueue] with no persistence (web-safe).
  static Future<OperationQueue> buildQueue({int maxSize = 100}) async {
    final persistence = QueuePersistence(db: null);
    final queue = OperationQueue(
      persistence: persistence,
      maxSize: maxSize,
    );
    await queue.init();
    return queue;
  }
}
