import '../../core/ultra_config.dart';
import '../conflict_policy.dart';

/// Conflict resolution strategy: **Custom**.
///
/// Delegates resolution to the [ConflictHandler] provided in
/// [TableSyncConfig.customConflictHandler].
///
/// Throws [StateError] if no handler is registered.
class CustomMergeStrategy {
  final ConflictHandler handler;

  const CustomMergeStrategy({required this.handler});

  static const ConflictPolicy policy = ConflictPolicy.custom;

  Future<Map<String, dynamic>> resolve({
    required Map<String, dynamic> localRecord,
    required Map<String, dynamic> serverRecord,
  }) async {
    return handler(localRecord, serverRecord);
  }
}
