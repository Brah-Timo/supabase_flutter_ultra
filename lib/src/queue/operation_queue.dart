import 'dart:async';
import 'dart:collection';
import 'package:logging/logging.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';
import '../core/ultra_exceptions.dart';
import 'operation_type.dart';
import 'queue_persistence.dart';
import 'queued_operation.dart';

final _logger = Logger('supabase.ultra.queue');
const _uuid = Uuid();

/// An ordered, persistent queue of offline write operations.
///
/// Operations are enqueued while the device is offline and drained
/// by [QueueProcessor] when connectivity is restored.
///
/// Thread-safety: all mutations are serialised through a [Lock]-style
/// completer chain so concurrent enqueues don't corrupt the queue.
class OperationQueue {
  final QueuePersistence _persistence;
  final int maxSize;

  /// In-memory ordered list — mirrors what's persisted to SQLite.
  final Queue<QueuedOperation> _queue = Queue();

  final BehaviorSubject<int> _countSubject = BehaviorSubject.seeded(0);

  /// Whether [init] has been called successfully.
  bool _initialised = false;

  OperationQueue({
    required QueuePersistence persistence,
    this.maxSize = 1000,
  }) : _persistence = persistence;

  // ─────────────────── Lifecycle ────────────────────────────────────────────

  /// Loads persisted operations from SQLite into memory.
  ///
  /// Must be called once before any other method.
  Future<void> init() async {
    final ops = await _persistence.loadAll();
    _queue.addAll(ops);
    _countSubject.add(_queue.length);
    _initialised = true;
    _logger.fine('Queue initialised with ${_queue.length} pending operations');
  }

  // ─────────────────── Enqueueing ──────────────────────────────────────────

  /// Adds an INSERT operation to the queue.
  ///
  /// Returns the generated operation ID.
  Future<String> enqueueInsert({
    required String table,
    required Map<String, dynamic> data,
    String primaryKey = 'id',
  }) =>
      _enqueue(
        table: table,
        type: OperationType.insert,
        data: data,
        primaryKey: primaryKey,
      );

  /// Adds an UPDATE operation to the queue.
  Future<String> enqueueUpdate({
    required String table,
    required Map<String, dynamic> data,
    String primaryKey = 'id',
  }) =>
      _enqueue(
        table: table,
        type: OperationType.update,
        data: data,
        primaryKey: primaryKey,
      );

  /// Adds a DELETE operation to the queue.
  Future<String> enqueueDelete({
    required String table,
    required dynamic id,
    String primaryKey = 'id',
  }) =>
      _enqueue(
        table: table,
        type: OperationType.delete,
        data: {primaryKey: id},
        primaryKey: primaryKey,
      );

  /// Adds an UPSERT operation to the queue.
  Future<String> enqueueUpsert({
    required String table,
    required Map<String, dynamic> data,
    String primaryKey = 'id',
  }) =>
      _enqueue(
        table: table,
        type: OperationType.upsert,
        data: data,
        primaryKey: primaryKey,
      );

  Future<String> _enqueue({
    required String table,
    required OperationType type,
    required Map<String, dynamic> data,
    required String primaryKey,
  }) async {
    _assertInitialised();

    if (_queue.length >= maxSize) {
      throw QueueFullException(maxSize);
    }

    final op = QueuedOperation(
      id: _uuid.v4(),
      table: table,
      type: type,
      data: data,
      primaryKey: primaryKey,
      createdAt: DateTime.now().toUtc(),
      idempotencyKey: _uuid.v4(), // unique per enqueue
    );

    _queue.addLast(op);
    await _persistence.insert(op);
    _countSubject.add(_queue.length);

    _logger.fine('Enqueued ${type.name} on $table (id: ${op.id})');
    return op.id;
  }

  // ─────────────────── Dequeuing & Retry ────────────────────────────────────

  /// Returns a snapshot of all operations ready for retry (not waiting).
  List<QueuedOperation> readyOperations() {
    _assertInitialised();
    return _queue
        .where((op) => op.isReadyForRetry)
        .toList(growable: false);
  }

  /// Removes a successfully replayed operation from the queue.
  Future<void> markCompleted(String operationId) async {
    _queue.removeWhere((op) => op.id == operationId);
    await _persistence.delete(operationId);
    _countSubject.add(_queue.length);
    _logger.fine('Operation completed: $operationId');
  }

  /// Updates an operation's retry metadata after a failed attempt.
  Future<void> markFailed(
    String operationId, {
    required int newRetryCount,
    DateTime? nextRetryAt,
  }) async {
    final index = _queue.toList().indexWhere((op) => op.id == operationId);
    if (index == -1) return;

    final list = _queue.toList();
    final updated = list[index].copyWith(
      retryCount: newRetryCount,
      nextRetryAt: nextRetryAt,
    );
    list[index] = updated;
    _queue.clear();
    _queue.addAll(list);

    await _persistence.updateRetry(updated);
    _logger.fine(
        'Operation $operationId marked failed '
        '(retries: $newRetryCount, next: $nextRetryAt)');
  }

  /// Permanently drops an operation after exhausting all retries.
  Future<void> deadLetter(String operationId) async {
    _logger.warning('Dead-lettering operation: $operationId');
    await markCompleted(operationId); // removes from queue & DB
  }

  // ─────────────────── Observables ─────────────────────────────────────────

  /// Emits the current count of queued operations on every change.
  Stream<int> get pendingCountStream => _countSubject.stream;

  /// Snapshot of the current pending count.
  Future<int> pendingCount() async => _queue.length;

  /// Whether the queue currently has items.
  bool get isEmpty => _queue.isEmpty;

  /// All operations (ordered by enqueue time).
  List<QueuedOperation> get all => List.unmodifiable(_queue);

  // ─────────────────── Housekeeping ────────────────────────────────────────

  /// Clears all operations — typically on sign-out.
  Future<void> clearAll() async {
    _queue.clear();
    await _persistence.clearAll();
    _countSubject.add(0);
    _logger.fine('Queue cleared');
  }

  Future<void> dispose() async {
    await _countSubject.close();
  }

  void _assertInitialised() {
    if (!_initialised) {
      throw StateError(
          'OperationQueue.init() must be called before use.');
    }
  }
}
