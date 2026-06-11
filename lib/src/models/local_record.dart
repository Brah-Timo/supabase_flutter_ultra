import 'package:meta/meta.dart';
import 'sync_metadata.dart';

/// A record that exists in the local cache, augmented with [SyncMetadata].
///
/// Use this model when you need to render UI that distinguishes between
/// locally-created records, synced records, and dirty records:
///
/// ```dart
/// final records = todos.map((row) => LocalRecord.fromMap(row)).toList();
/// final pendingTodos = records.where((r) => r.meta.isDirty).toList();
/// ```
@immutable
class LocalRecord {
  /// The raw record data as returned by Supabase / the cache.
  final Map<String, dynamic> data;

  /// Sync metadata extracted from the record.
  final SyncMetadata meta;

  const LocalRecord({
    required this.data,
    required this.meta,
  });

  factory LocalRecord.fromMap(Map<String, dynamic> map) {
    // Extract sync metadata keys, leave the rest in data
    final meta = SyncMetadata.fromMap(map);
    final data = Map<String, dynamic>.from(map)
      ..removeWhere((k, _) => k.startsWith('_sync_') || k.startsWith('_is_'));
    return LocalRecord(data: data, meta: meta);
  }

  /// Convenience: the primary key value (assumes `id`).
  dynamic get id => data['id'];

  bool get isSynced => !meta.isDirty && !meta.isLocalOnly;
  bool get isPending => meta.isDirty || meta.isLocalOnly;

  @override
  String toString() =>
      'LocalRecord(id: $id, synced: $isSynced, data keys: ${data.keys.toList()})';
}
