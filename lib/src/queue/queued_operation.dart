import 'dart:convert';
import 'package:meta/meta.dart';
import 'operation_type.dart';

/// A single DML operation that could not be sent to Supabase while offline
/// and is waiting in the queue to be replayed when the device reconnects.
@immutable
class QueuedOperation {
  /// Unique identifier (UUID v4) for this operation.
  final String id;

  /// Target Supabase table name.
  final String table;

  /// The type of operation (insert / update / delete / upsert).
  final OperationType type;

  /// The row data to write.
  ///
  /// - **insert / upsert**: full record including generated local ID.
  /// - **update**: only the changed fields + primary key.
  /// - **delete**: just the primary key field, e.g. `{'id': '123'}`.
  final Map<String, dynamic> data;

  /// Primary key column name for this table. Usually `'id'`.
  final String primaryKey;

  /// When this operation was created (device local time, UTC).
  final DateTime createdAt;

  /// How many times this operation has been attempted.
  final int retryCount;

  /// When the next retry should be attempted (null = ready immediately).
  final DateTime? nextRetryAt;

  /// Optional idempotency key sent to Supabase to prevent double-writes.
  final String? idempotencyKey;

  /// Optional conflict resolution policy override for this specific operation.
  final String? conflictPolicyOverride;

  const QueuedOperation({
    required this.id,
    required this.table,
    required this.type,
    required this.data,
    this.primaryKey = 'id',
    required this.createdAt,
    this.retryCount = 0,
    this.nextRetryAt,
    this.idempotencyKey,
    this.conflictPolicyOverride,
  });

  // ─────────────────── Derived helpers ─────────────────────────────────────

  /// The value of the primary key field in [data].
  dynamic get recordId => data[primaryKey];

  /// Whether this operation is ready to be retried right now.
  bool get isReadyForRetry =>
      nextRetryAt == null || DateTime.now().isAfter(nextRetryAt!);

  // ─────────────────── Serialization ───────────────────────────────────────

  Map<String, dynamic> toMap() => {
        'id': id,
        'table_name': table,
        'operation_type': type.name,
        'data': jsonEncode(data),
        'primary_key': primaryKey,
        'created_at': createdAt.toUtc().toIso8601String(),
        'retry_count': retryCount,
        'next_retry_at': nextRetryAt?.toUtc().toIso8601String(),
        'idempotency_key': idempotencyKey,
        'conflict_policy_override': conflictPolicyOverride,
      };

  factory QueuedOperation.fromMap(Map<String, dynamic> map) =>
      QueuedOperation(
        id: map['id'] as String,
        table: map['table_name'] as String,
        type: OperationTypeX.fromString(map['operation_type'] as String),
        data: jsonDecode(map['data'] as String) as Map<String, dynamic>,
        primaryKey: map['primary_key'] as String? ?? 'id',
        createdAt: DateTime.parse(map['created_at'] as String).toLocal(),
        retryCount: (map['retry_count'] as int?) ?? 0,
        nextRetryAt: map['next_retry_at'] != null
            ? DateTime.parse(map['next_retry_at'] as String).toLocal()
            : null,
        idempotencyKey: map['idempotency_key'] as String?,
        conflictPolicyOverride: map['conflict_policy_override'] as String?,
      );

  QueuedOperation copyWith({
    int? retryCount,
    DateTime? nextRetryAt,
    String? idempotencyKey,
  }) =>
      QueuedOperation(
        id: id,
        table: table,
        type: type,
        data: data,
        primaryKey: primaryKey,
        createdAt: createdAt,
        retryCount: retryCount ?? this.retryCount,
        nextRetryAt: nextRetryAt ?? this.nextRetryAt,
        idempotencyKey: idempotencyKey ?? this.idempotencyKey,
        conflictPolicyOverride: conflictPolicyOverride,
      );

  @override
  String toString() =>
      'QueuedOperation(id: $id, table: $table, type: ${type.name}, '
      'retries: $retryCount, ready: $isReadyForRetry)';
}
