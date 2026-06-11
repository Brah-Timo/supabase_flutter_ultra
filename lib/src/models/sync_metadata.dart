import 'package:meta/meta.dart';

/// Metadata injected into every locally managed record to track its sync state.
///
/// Add `_sync_at` and `_sync_version` columns to your Supabase tables to use
/// the full delta sync and conflict resolution features:
///
/// ```sql
/// ALTER TABLE todos
///   ADD COLUMN _sync_at      TIMESTAMPTZ DEFAULT now(),
///   ADD COLUMN _sync_version INTEGER     DEFAULT 0;
/// ```
@immutable
class SyncMetadata {
  /// When this record was last synchronised with the server.
  final DateTime? syncAt;

  /// Monotonically increasing version counter — incremented on each sync.
  final int syncVersion;

  /// Whether this record has pending local changes not yet synced.
  final bool isDirty;

  /// Whether this record was created locally while offline
  /// and has not yet been confirmed by the server.
  final bool isLocalOnly;

  const SyncMetadata({
    this.syncAt,
    this.syncVersion = 0,
    this.isDirty = false,
    this.isLocalOnly = false,
  });

  static const initial = SyncMetadata(isLocalOnly: true, isDirty: true);

  SyncMetadata copyWith({
    DateTime? syncAt,
    int? syncVersion,
    bool? isDirty,
    bool? isLocalOnly,
  }) =>
      SyncMetadata(
        syncAt: syncAt ?? this.syncAt,
        syncVersion: syncVersion ?? this.syncVersion,
        isDirty: isDirty ?? this.isDirty,
        isLocalOnly: isLocalOnly ?? this.isLocalOnly,
      );

  Map<String, dynamic> toMap() => {
        '_sync_at': syncAt?.toUtc().toIso8601String(),
        '_sync_version': syncVersion,
        '_is_dirty': isDirty,
        '_is_local_only': isLocalOnly,
      };

  factory SyncMetadata.fromMap(Map<String, dynamic> map) => SyncMetadata(
        syncAt: map['_sync_at'] != null
            ? DateTime.parse(map['_sync_at'] as String).toLocal()
            : null,
        syncVersion: (map['_sync_version'] as int?) ?? 0,
        isDirty: (map['_is_dirty'] as bool?) ?? false,
        isLocalOnly: (map['_is_local_only'] as bool?) ?? false,
      );

  @override
  String toString() =>
      'SyncMetadata(version: $syncVersion, dirty: $isDirty, '
      'localOnly: $isLocalOnly, syncAt: $syncAt)';
}
