/// Exception hierarchy for supabase_flutter_ultra.
///
/// All exceptions extend [UltraException] so callers can catch
/// the entire family with a single `catch (e) on UltraException`.
library;

/// Base class for all supabase_flutter_ultra exceptions.
class UltraException implements Exception {
  /// Human-readable description of what went wrong.
  final String message;

  /// Optional underlying cause (e.g. a [PostgrestException]).
  final Object? cause;

  const UltraException(this.message, {this.cause});

  @override
  String toString() => cause != null
      ? 'UltraException: $message (caused by: $cause)'
      : 'UltraException: $message';
}

// ─────────────────────────── Cache Exceptions ────────────────────────────────

/// Thrown when a cache read or write operation fails.
class CacheException extends UltraException {
  const CacheException(super.message, {super.cause});

  @override
  String toString() => cause != null
      ? 'CacheException: $message (caused by: $cause)'
      : 'CacheException: $message';
}

/// Thrown when a cache entry is expired and no network fallback is available.
class CacheExpiredException extends CacheException {
  final String cacheKey;
  const CacheExpiredException(this.cacheKey)
      : super('Cache entry expired and no network available: $cacheKey');
}

// ─────────────────────────── Queue Exceptions ────────────────────────────────

/// Thrown when the operation queue is full and cannot accept new items.
class QueueFullException extends UltraException {
  final int maxSize;
  const QueueFullException(this.maxSize)
      : super('Operation queue is full (max: $maxSize). '
            'Call forceSync() or increase maxQueueSize.');
}

/// Thrown when a queued operation fails after exhausting all retries.
class QueueOperationFailedException extends UltraException {
  /// The ID of the operation that failed.
  final String operationId;

  /// Number of retry attempts made.
  final int retryCount;

  const QueueOperationFailedException({
    required this.operationId,
    required this.retryCount,
    required String message,
    Object? cause,
  }) : super(message, cause: cause);

  @override
  String toString() =>
      'QueueOperationFailedException: $message '
      '(id: $operationId, retries: $retryCount)';
}

// ─────────────────────────── Sync Exceptions ─────────────────────────────────

/// Thrown when a sync cycle fails to complete.
class SyncException extends UltraException {
  const SyncException(super.message, {super.cause});

  @override
  String toString() => cause != null
      ? 'SyncException: $message (caused by: $cause)'
      : 'SyncException: $message';
}

/// Thrown when delta sync detects schema incompatibilities.
class SchemaMismatchException extends SyncException {
  final String table;
  const SchemaMismatchException(this.table)
      : super('Schema mismatch detected for table "$table". '
            'Run migrations before syncing.');
}

// ─────────────────────────── Conflict Exceptions ─────────────────────────────

/// Thrown when a conflict cannot be resolved automatically.
class ConflictResolutionException extends UltraException {
  /// The table where the conflict occurred.
  final String table;

  /// The primary key value of the conflicting record.
  final dynamic recordId;

  const ConflictResolutionException({
    required this.table,
    required this.recordId,
    required String message,
    Object? cause,
  }) : super(message, cause: cause);

  @override
  String toString() =>
      'ConflictResolutionException: $message '
      '(table: $table, id: $recordId)';
}

// ─────────────────────────── Network Exceptions ──────────────────────────────

/// Thrown when an operation is attempted that requires network
/// but none is available and no offline fallback exists.
class OfflineModeException extends UltraException {
  const OfflineModeException({
    String message =
        'Device is offline and no cached data is available for this query.',
  }) : super(message);
}

/// Thrown when the Supabase endpoint is unreachable (DNS / firewall issues).
class EndpointUnreachableException extends UltraException {
  final String endpoint;
  const EndpointUnreachableException(this.endpoint)
      : super('Supabase endpoint is unreachable: $endpoint');
}

// ─────────────────────────── Initialization Exceptions ───────────────────────

/// Thrown when [SupabaseUltra] is used before [SupabaseUltra.initialize].
class NotInitializedException extends UltraException {
  const NotInitializedException()
      : super(
            'SupabaseUltra has not been initialized. '
            'Call SupabaseUltra.initialize() before using the client.');
}

/// Thrown when [SupabaseUltra.initialize] is called more than once.
class AlreadyInitializedException extends UltraException {
  const AlreadyInitializedException()
      : super(
            'SupabaseUltra has already been initialized. '
            'Call SupabaseUltra.reset() first if you need to reinitialize.');
}
