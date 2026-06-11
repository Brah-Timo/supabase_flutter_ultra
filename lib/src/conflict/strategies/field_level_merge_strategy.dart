import '../conflict_policy.dart';

/// Conflict resolution strategy: **Field-Level Merge**.
///
/// Produces a merged record that contains:
/// - Fields changed only locally → local value
/// - Fields changed only on server → server value
/// - Fields changed on **both** sides → resolved by [fieldConflictWinner]
///
/// This strategy compares both versions against a [baseRecord] (the last
/// known common ancestor). When no base is available, fields present only
/// in one version are included, and overlapping fields use [serverRecord]
/// by default.
///
/// ## Example
/// ```
/// base:   {title: 'Buy milk', done: false, notes: ''}
/// local:  {title: 'Buy oat milk', done: false, notes: 'almond ok too'}
/// server: {title: 'Buy milk', done: true, notes: ''}
///
/// merged: {title: 'Buy oat milk',  ← local-only change
///          done: true,              ← server-only change
///          notes: 'almond ok too'} ← local-only change
/// ```
class FieldLevelMergeStrategy {
  /// Which side wins when the same field changed on both sides.
  final FieldConflictWinner fieldConflictWinner;

  /// Fields that are always taken from the server (e.g. server timestamps).
  final Set<String> serverOnlyFields;

  const FieldLevelMergeStrategy({
    this.fieldConflictWinner = FieldConflictWinner.server,
    this.serverOnlyFields = const {'created_at', 'updated_at'},
  });

  static const ConflictPolicy policy = ConflictPolicy.fieldLevelMerge;

  Future<Map<String, dynamic>> resolve({
    required Map<String, dynamic> localRecord,
    required Map<String, dynamic> serverRecord,
    Map<String, dynamic>? baseRecord,
  }) async {
    final merged = <String, dynamic>{};
    final allKeys = {
      ...localRecord.keys,
      ...serverRecord.keys,
    };

    for (final key in allKeys) {
      // Server-only fields always win
      if (serverOnlyFields.contains(key)) {
        merged[key] = serverRecord[key];
        continue;
      }

      final localVal = localRecord[key];
      final serverVal = serverRecord[key];
      final baseVal = baseRecord?[key];

      if (baseRecord != null) {
        final localChanged = localVal != baseVal;
        final serverChanged = serverVal != baseVal;

        if (localChanged && !serverChanged) {
          // Only local changed
          merged[key] = localVal;
        } else if (!localChanged && serverChanged) {
          // Only server changed
          merged[key] = serverVal;
        } else if (localChanged && serverChanged) {
          // Both changed — apply winner policy
          merged[key] = fieldConflictWinner == FieldConflictWinner.local
              ? localVal
              : serverVal;
        } else {
          // Neither changed — use either (they're equal)
          merged[key] = serverVal;
        }
      } else {
        // No base — can't determine who changed what.
        // Use local if it exists, otherwise server.
        if (localRecord.containsKey(key) && serverRecord.containsKey(key)) {
          merged[key] = fieldConflictWinner == FieldConflictWinner.local
              ? localVal
              : serverVal;
        } else if (localRecord.containsKey(key)) {
          merged[key] = localVal;
        } else {
          merged[key] = serverVal;
        }
      }
    }

    return merged;
  }
}

/// Which side wins a field-level conflict (both local and server changed
/// the same field).
enum FieldConflictWinner {
  /// Server value overwrites local value.
  server,

  /// Local value overwrites server value.
  local,
}
