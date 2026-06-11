import 'package:meta/meta.dart';
import '../cache/cache_policy.dart';
import '../conflict/conflict_policy.dart';

/// Signature for a custom conflict resolution handler.
///
/// [localRecord]  — the version stored locally (potentially modified offline).
/// [serverRecord] — the version currently on the Supabase server.
///
/// Must return the record that should be persisted as the winner.
typedef ConflictHandler = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> localRecord,
  Map<String, dynamic> serverRecord,
);

// ─────────────────────────── Table-Level Config ───────────────────────────────

/// Fine-grained configuration for a single Supabase table.
@immutable
class TableSyncConfig {
  /// The caching policy for read queries on this table.
  final CachePolicy cachePolicy;

  /// Strategy for resolving write conflicts on this table.
  final ConflictPolicy conflictPolicy;

  /// Name of the primary key column. Defaults to `'id'`.
  final String primaryKey;

  /// Column used for timestamp-based conflict resolution.
  /// Set to `null` if the table has no `updated_at` column.
  final String? updatedAtField;

  /// When `true`, the engine respects an `is_deleted` boolean column
  /// instead of issuing hard `DELETE` statements.
  final bool supportsSoftDelete;

  /// Custom conflict handler invoked when [conflictPolicy] is
  /// [ConflictPolicy.custom].
  final ConflictHandler? customConflictHandler;

  /// Fields to exclude from field-level merge (e.g. server-only timestamps).
  final Set<String> serverOnlyFields;

  const TableSyncConfig({
    required this.cachePolicy,
    required this.conflictPolicy,
    this.primaryKey = 'id',
    this.updatedAtField = 'updated_at',
    this.supportsSoftDelete = false,
    this.customConflictHandler,
    this.serverOnlyFields = const {'created_at'},
  });

  TableSyncConfig copyWith({
    CachePolicy? cachePolicy,
    ConflictPolicy? conflictPolicy,
    String? primaryKey,
    String? updatedAtField,
    bool? supportsSoftDelete,
    ConflictHandler? customConflictHandler,
    Set<String>? serverOnlyFields,
  }) {
    return TableSyncConfig(
      cachePolicy: cachePolicy ?? this.cachePolicy,
      conflictPolicy: conflictPolicy ?? this.conflictPolicy,
      primaryKey: primaryKey ?? this.primaryKey,
      updatedAtField: updatedAtField ?? this.updatedAtField,
      supportsSoftDelete: supportsSoftDelete ?? this.supportsSoftDelete,
      customConflictHandler:
          customConflictHandler ?? this.customConflictHandler,
      serverOnlyFields: serverOnlyFields ?? this.serverOnlyFields,
    );
  }
}

// ─────────────────────────── Global Config ───────────────────────────────────

/// Global configuration for the [UltraClient].
///
/// Pass an instance to [SupabaseUltra.initialize] to customize behaviour.
///
/// ```dart
/// await SupabaseUltra.initialize(
///   url: supabaseUrl,
///   anonKey: supabaseKey,
///   config: UltraConfig(
///     defaultConflictPolicy: ConflictPolicy.lastWriteWins,
///     autoSyncOnReconnect: true,
///     tableConfigs: {
///       'todos': TableSyncConfig(
///         cachePolicy: CachePolicy.aggressive,
///         conflictPolicy: ConflictPolicy.clientWins,
///       ),
///     },
///   ),
/// );
/// ```
@immutable
class UltraConfig {
  /// Cache policy applied to all tables unless overridden by [tableConfigs].
  final CachePolicy defaultCachePolicy;

  /// Conflict resolution strategy for all tables unless overridden.
  final ConflictPolicy defaultConflictPolicy;

  /// Maximum number of operations the offline queue may hold.
  /// New writes are rejected with [QueueFullException] when exceeded.
  final int maxQueueSize;

  /// When `true`, a sync cycle starts automatically after reconnect.
  final bool autoSyncOnReconnect;

  /// Debounce delay before triggering sync after a reconnect event.
  final Duration reconnectSyncDelay;

  /// Per-table configuration overrides. Keys are table names.
  final Map<String, TableSyncConfig> tableConfigs;

  /// How long to buffer realtime events while the device is offline.
  final Duration realtimeEventBufferDuration;

  /// Maximum number of realtime events to buffer per channel.
  final int maxBufferedRealtimeEvents;

  /// When `true`, verbose debug logs are emitted via [logging] package.
  final bool enableDebugLogging;

  /// Base retry delay for failed queue operations.
  final Duration baseRetryDelay;

  /// Maximum retry delay (exponential back-off cap).
  final Duration maxRetryDelay;

  /// Maximum number of retry attempts for a single queued operation.
  final int maxRetryAttempts;

  /// Interval for the periodic background sync scheduler.
  /// Set to [Duration.zero] to disable periodic sync.
  final Duration periodicSyncInterval;

  const UltraConfig({
    this.defaultCachePolicy = const CachePolicy(
      maxAge: Duration(hours: 1),
      maxEntries: 500,
      strategy: CacheStrategy.networkFirstWithFallback,
    ),
    this.defaultConflictPolicy = ConflictPolicy.lastWriteWins,
    this.maxQueueSize = 1000,
    this.autoSyncOnReconnect = true,
    this.reconnectSyncDelay = const Duration(seconds: 2),
    this.tableConfigs = const {},
    this.realtimeEventBufferDuration = const Duration(minutes: 30),
    this.maxBufferedRealtimeEvents = 500,
    this.enableDebugLogging = false,
    this.baseRetryDelay = const Duration(seconds: 5),
    this.maxRetryDelay = const Duration(minutes: 5),
    this.maxRetryAttempts = 10,
    this.periodicSyncInterval = const Duration(minutes: 15),
  });

  /// Returns [TableSyncConfig] for [table], falling back to global defaults.
  TableSyncConfig configFor(String table) {
    return tableConfigs[table] ??
        TableSyncConfig(
          cachePolicy: defaultCachePolicy,
          conflictPolicy: defaultConflictPolicy,
        );
  }

  UltraConfig copyWith({
    CachePolicy? defaultCachePolicy,
    ConflictPolicy? defaultConflictPolicy,
    int? maxQueueSize,
    bool? autoSyncOnReconnect,
    Duration? reconnectSyncDelay,
    Map<String, TableSyncConfig>? tableConfigs,
    Duration? realtimeEventBufferDuration,
    int? maxBufferedRealtimeEvents,
    bool? enableDebugLogging,
    Duration? baseRetryDelay,
    Duration? maxRetryDelay,
    int? maxRetryAttempts,
    Duration? periodicSyncInterval,
  }) {
    return UltraConfig(
      defaultCachePolicy: defaultCachePolicy ?? this.defaultCachePolicy,
      defaultConflictPolicy:
          defaultConflictPolicy ?? this.defaultConflictPolicy,
      maxQueueSize: maxQueueSize ?? this.maxQueueSize,
      autoSyncOnReconnect: autoSyncOnReconnect ?? this.autoSyncOnReconnect,
      reconnectSyncDelay: reconnectSyncDelay ?? this.reconnectSyncDelay,
      tableConfigs: tableConfigs ?? this.tableConfigs,
      realtimeEventBufferDuration:
          realtimeEventBufferDuration ?? this.realtimeEventBufferDuration,
      maxBufferedRealtimeEvents:
          maxBufferedRealtimeEvents ?? this.maxBufferedRealtimeEvents,
      enableDebugLogging: enableDebugLogging ?? this.enableDebugLogging,
      baseRetryDelay: baseRetryDelay ?? this.baseRetryDelay,
      maxRetryDelay: maxRetryDelay ?? this.maxRetryDelay,
      maxRetryAttempts: maxRetryAttempts ?? this.maxRetryAttempts,
      periodicSyncInterval: periodicSyncInterval ?? this.periodicSyncInterval,
    );
  }
}
