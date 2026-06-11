/// Determines how the [ConflictResolver] handles a write conflict —
/// a situation where both the local client and the server have modified
/// the same record independently.
enum ConflictPolicy {
  /// The server version always wins. Local changes are discarded.
  /// Safe default for read-heavy apps.
  serverWins,

  /// The local (client) version always wins. Server changes are overwritten.
  /// Use only when you're certain client data is authoritative.
  clientWins,

  /// The version with the most recent `updated_at` timestamp wins.
  /// Most balanced strategy for collaborative apps.
  lastWriteWins,

  /// Field-by-field merge: non-conflicting fields are merged automatically;
  /// conflicting fields use the server value by default.
  fieldLevelMerge,

  /// Calls [TableSyncConfig.customConflictHandler] for full control.
  custom,
}
