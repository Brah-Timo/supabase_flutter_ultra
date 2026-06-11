import '../conflict_policy.dart';

/// Conflict resolution strategy: **Last Write Wins**.
///
/// Compares `updated_at` timestamps from both versions and returns
/// the record with the most recent timestamp.
///
/// Falls back to [serverRecord] when timestamps are equal or missing.
class LastWriteWinsStrategy {
  /// The name of the timestamp column to compare.
  final String updatedAtField;

  const LastWriteWinsStrategy({this.updatedAtField = 'updated_at'});

  static const ConflictPolicy policy = ConflictPolicy.lastWriteWins;

  Future<Map<String, dynamic>> resolve({
    required Map<String, dynamic> localRecord,
    required Map<String, dynamic> serverRecord,
  }) async {
    final localTs = _parseTimestamp(localRecord[updatedAtField]);
    final serverTs = _parseTimestamp(serverRecord[updatedAtField]);

    if (localTs == null && serverTs == null) return serverRecord;
    if (localTs == null) return serverRecord;
    if (serverTs == null) return localRecord;

    // Local is strictly newer → local wins
    if (localTs.isAfter(serverTs)) return localRecord;

    // Server is newer or equal → server wins
    return serverRecord;
  }

  DateTime? _parseTimestamp(dynamic value) {
    if (value == null) return null;
    try {
      return DateTime.parse(value.toString()).toUtc();
    } catch (_) {
      return null;
    }
  }
}
