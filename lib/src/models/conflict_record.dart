import 'package:meta/meta.dart';
import '../conflict/conflict_policy.dart';

/// Represents a conflict that was detected but could not be resolved
/// automatically (e.g. [ConflictPolicy.custom] with no handler, or
/// when the app wants to surface conflicts to the user for manual resolution).
@immutable
class ConflictRecord {
  /// Unique ID for tracking this conflict.
  final String id;

  /// The table where the conflict occurred.
  final String table;

  /// The primary key of the conflicting record.
  final dynamic recordId;

  /// The locally modified version.
  final Map<String, dynamic> localRecord;

  /// The version on the server.
  final Map<String, dynamic> serverRecord;

  /// The policy that was in effect when the conflict was detected.
  final ConflictPolicy policy;

  /// When this conflict was recorded.
  final DateTime detectedAt;

  /// Whether the user/app has resolved this conflict.
  final bool isResolved;

  /// The resolved record, if [isResolved] is true.
  final Map<String, dynamic>? resolvedRecord;

  const ConflictRecord({
    required this.id,
    required this.table,
    required this.recordId,
    required this.localRecord,
    required this.serverRecord,
    required this.policy,
    required this.detectedAt,
    this.isResolved = false,
    this.resolvedRecord,
  });

  ConflictRecord markResolved(Map<String, dynamic> winner) => ConflictRecord(
        id: id,
        table: table,
        recordId: recordId,
        localRecord: localRecord,
        serverRecord: serverRecord,
        policy: policy,
        detectedAt: detectedAt,
        isResolved: true,
        resolvedRecord: winner,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'table': table,
        'record_id': recordId.toString(),
        'local_record': localRecord,
        'server_record': serverRecord,
        'policy': policy.name,
        'detected_at': detectedAt.toIso8601String(),
        'is_resolved': isResolved,
        'resolved_record': resolvedRecord,
      };

  @override
  String toString() =>
      'ConflictRecord(table: $table, id: $recordId, resolved: $isResolved)';
}
