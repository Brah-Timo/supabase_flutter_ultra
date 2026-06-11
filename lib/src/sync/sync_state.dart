import 'package:meta/meta.dart';

/// All possible states of the [SyncEngine].
enum SyncStatus {
  /// No sync has run yet since app start.
  idle,

  /// A sync cycle is currently running.
  syncing,

  /// The last sync completed without errors.
  completed,

  /// The last sync completed but some operations failed or were dead-lettered.
  completedWithErrors,

  /// The device is offline — sync is paused.
  offline,

  /// A critical error stopped the sync cycle.
  error,
}

/// Immutable snapshot of the sync engine's current state.
@immutable
class SyncState {
  final SyncStatus status;

  /// When the last successful sync completed. Null if never synced.
  final DateTime? lastSyncAt;

  /// Number of operations processed in the last cycle.
  final int operationsProcessed;

  /// Number of conflicts detected in the last cycle.
  final int conflictsDetected;

  /// Number of conflicts resolved successfully.
  final int conflictsResolved;

  /// Error message if [status] is [SyncStatus.error].
  final String? errorMessage;

  const SyncState({
    required this.status,
    this.lastSyncAt,
    this.operationsProcessed = 0,
    this.conflictsDetected = 0,
    this.conflictsResolved = 0,
    this.errorMessage,
  });

  static const initial = SyncState(status: SyncStatus.idle);

  bool get isSyncing => status == SyncStatus.syncing;
  bool get isOffline => status == SyncStatus.offline;
  bool get hasError => status == SyncStatus.error;
  bool get isHealthy =>
      status == SyncStatus.completed || status == SyncStatus.idle;

  SyncState copyWith({
    SyncStatus? status,
    DateTime? lastSyncAt,
    int? operationsProcessed,
    int? conflictsDetected,
    int? conflictsResolved,
    String? errorMessage,
  }) =>
      SyncState(
        status: status ?? this.status,
        lastSyncAt: lastSyncAt ?? this.lastSyncAt,
        operationsProcessed:
            operationsProcessed ?? this.operationsProcessed,
        conflictsDetected: conflictsDetected ?? this.conflictsDetected,
        conflictsResolved: conflictsResolved ?? this.conflictsResolved,
        errorMessage: errorMessage,
      );

  @override
  String toString() =>
      'SyncState($status, last: $lastSyncAt, '
      'ops: $operationsProcessed, conflicts: $conflictsDetected)';
}

/// Summary returned by [SyncEngine.sync] / [UltraClient.forceSync].
@immutable
class SyncResult {
  final bool success;
  final int operationsReplayed;
  final int operationsFailed;
  final int conflictsDetected;
  final int conflictsResolved;
  final Duration duration;
  final String? errorMessage;

  const SyncResult({
    required this.success,
    this.operationsReplayed = 0,
    this.operationsFailed = 0,
    this.conflictsDetected = 0,
    this.conflictsResolved = 0,
    required this.duration,
    this.errorMessage,
  });

  factory SyncResult.failure(String message, Duration duration) => SyncResult(
        success: false,
        duration: duration,
        errorMessage: message,
      );

  @override
  String toString() =>
      'SyncResult(ok: $success, replayed: $operationsReplayed, '
      'failed: $operationsFailed, conflicts: $conflictsDetected, '
      'duration: ${duration.inMilliseconds}ms)';
}
