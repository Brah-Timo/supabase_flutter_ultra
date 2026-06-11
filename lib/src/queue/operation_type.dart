/// The type of DML operation stored in the offline queue.
enum OperationType {
  /// `INSERT INTO table (...)` — creates a new row.
  insert,

  /// `UPDATE table SET ... WHERE id = ?` — modifies an existing row.
  update,

  /// `DELETE FROM table WHERE id = ?` — removes a row.
  delete,

  /// `UPSERT` — insert-or-update (uses Supabase's `upsert` API).
  upsert,
}

extension OperationTypeX on OperationType {
  String get name {
    switch (this) {
      case OperationType.insert:
        return 'insert';
      case OperationType.update:
        return 'update';
      case OperationType.delete:
        return 'delete';
      case OperationType.upsert:
        return 'upsert';
    }
  }

  static OperationType fromString(String s) {
    switch (s) {
      case 'insert':
        return OperationType.insert;
      case 'update':
        return OperationType.update;
      case 'delete':
        return OperationType.delete;
      case 'upsert':
        return OperationType.upsert;
      default:
        throw ArgumentError('Unknown OperationType: $s');
    }
  }
}
