import 'package:logging/logging.dart';
import '../core/ultra_config.dart';
import '../core/ultra_exceptions.dart';
import 'conflict_policy.dart';
import 'strategies/client_wins_strategy.dart';
import 'strategies/custom_merge_strategy.dart';
import 'strategies/field_level_merge_strategy.dart';
import 'strategies/last_write_wins_strategy.dart';
import 'strategies/server_wins_strategy.dart';

final _logger = Logger('supabase.ultra.conflict');

/// Result of a single conflict resolution attempt.
class ConflictResolution {
  /// The record that won the conflict and should be persisted.
  final Map<String, dynamic> winner;

  /// Whether an actual conflict was detected (both sides differed).
  final bool hadConflict;

  /// The policy that was applied.
  final ConflictPolicy appliedPolicy;

  const ConflictResolution({
    required this.winner,
    required this.hadConflict,
    required this.appliedPolicy,
  });
}

/// Dispatches conflict resolution to the appropriate strategy
/// based on [UltraConfig] or [TableSyncConfig] settings.
class ConflictResolver {
  final UltraConfig _config;

  const ConflictResolver({required UltraConfig config}) : _config = config;

  /// Resolves a conflict for a single record.
  ///
  /// [localRecord]  — the version stored in the local cache / queue.
  /// [serverRecord] — the version fetched from Supabase.
  /// [config]       — the per-table config to use.
  /// [recordId]     — used for logging only.
  Future<ConflictResolution> resolve({
    required String table,
    required dynamic recordId,
    required Map<String, dynamic> serverRecord,
    required TableSyncConfig config,
    Map<String, dynamic>? localRecord,
    Map<String, dynamic>? baseRecord,
  }) async {
    // If no local record exists, there is no conflict — use server.
    if (localRecord == null) {
      return ConflictResolution(
        winner: serverRecord,
        hadConflict: false,
        appliedPolicy: config.conflictPolicy,
      );
    }

    // Quick equality check — no conflict if records are identical.
    if (_deepEquals(localRecord, serverRecord)) {
      return ConflictResolution(
        winner: serverRecord,
        hadConflict: false,
        appliedPolicy: config.conflictPolicy,
      );
    }

    _logger.fine(
        'Conflict detected on $table[$recordId] — '
        'applying ${config.conflictPolicy}');

    try {
      final winner = await _dispatch(
        policy: config.conflictPolicy,
        localRecord: localRecord,
        serverRecord: serverRecord,
        baseRecord: baseRecord,
        config: config,
      );

      _logger.fine('Conflict resolved: $table[$recordId] → ${config.conflictPolicy}');

      return ConflictResolution(
        winner: winner,
        hadConflict: true,
        appliedPolicy: config.conflictPolicy,
      );
    } catch (e, st) {
      _logger.severe(
          'Conflict resolution failed: $table[$recordId]', e, st);
      throw ConflictResolutionException(
        table: table,
        recordId: recordId,
        message: 'Resolution failed: $e',
        cause: e,
      );
    }
  }

  // ─────────────────── Dispatch ─────────────────────────────────────────────

  Future<Map<String, dynamic>> _dispatch({
    required ConflictPolicy policy,
    required Map<String, dynamic> localRecord,
    required Map<String, dynamic> serverRecord,
    required TableSyncConfig config,
    Map<String, dynamic>? baseRecord,
  }) async {
    switch (policy) {
      case ConflictPolicy.serverWins:
        return const ServerWinsStrategy().resolve(
          localRecord: localRecord,
          serverRecord: serverRecord,
        );

      case ConflictPolicy.clientWins:
        return const ClientWinsStrategy().resolve(
          localRecord: localRecord,
          serverRecord: serverRecord,
        );

      case ConflictPolicy.lastWriteWins:
        return LastWriteWinsStrategy(
          updatedAtField: config.updatedAtField ?? 'updated_at',
        ).resolve(
          localRecord: localRecord,
          serverRecord: serverRecord,
        );

      case ConflictPolicy.fieldLevelMerge:
        return FieldLevelMergeStrategy(
          serverOnlyFields: config.serverOnlyFields,
        ).resolve(
          localRecord: localRecord,
          serverRecord: serverRecord,
          baseRecord: baseRecord,
        );

      case ConflictPolicy.custom:
        final handler = config.customConflictHandler;
        if (handler == null) {
          throw StateError(
              'ConflictPolicy.custom requires a customConflictHandler '
              'in TableSyncConfig for table with this policy.');
        }
        return CustomMergeStrategy(handler: handler).resolve(
          localRecord: localRecord,
          serverRecord: serverRecord,
        );
    }
  }

  // ─────────────────── Helpers ─────────────────────────────────────────────

  bool _deepEquals(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key)) return false;
      final av = a[key];
      final bv = b[key];
      if (av is Map && bv is Map) {
        if (!_deepEquals(
          av.cast<String, dynamic>(),
          bv.cast<String, dynamic>(),
        )) return false;
      } else if (av != bv) {
        return false;
      }
    }
    return true;
  }
}
