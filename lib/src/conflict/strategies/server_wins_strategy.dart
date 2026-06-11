import '../conflict_policy.dart';

/// Conflict resolution strategy: **Server Wins**.
///
/// Discards all local changes in favour of the server version.
/// The safest strategy for data that is authoritative on the server
/// (e.g. computed fields, server-generated IDs).
class ServerWinsStrategy {
  const ServerWinsStrategy();

  static const ConflictPolicy policy = ConflictPolicy.serverWins;

  /// Returns [serverRecord] unchanged.
  Future<Map<String, dynamic>> resolve({
    required Map<String, dynamic> localRecord,
    required Map<String, dynamic> serverRecord,
  }) async {
    return serverRecord;
  }
}
