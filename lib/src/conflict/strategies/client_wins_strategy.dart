import '../conflict_policy.dart';

/// Conflict resolution strategy: **Client Wins**.
///
/// Discards all server changes in favour of the locally modified record.
/// Use only when the client is the single source of truth
/// (e.g. personal notes, device-specific settings).
class ClientWinsStrategy {
  const ClientWinsStrategy();

  static const ConflictPolicy policy = ConflictPolicy.clientWins;

  /// Returns [localRecord] unchanged.
  Future<Map<String, dynamic>> resolve({
    required Map<String, dynamic> localRecord,
    required Map<String, dynamic> serverRecord,
  }) async {
    return localRecord;
  }
}
