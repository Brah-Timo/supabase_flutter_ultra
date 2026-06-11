import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';

/// A simple Todo model demonstrating [LocalRecord] integration.
class Todo {
  final String id;
  final String title;
  final bool done;
  final DateTime? createdAt;

  /// Sync state — is this record confirmed on the server?
  final bool isSynced;

  const Todo({
    required this.id,
    required this.title,
    required this.done,
    this.createdAt,
    this.isSynced = true,
  });

  factory Todo.fromMap(Map<String, dynamic> map, {bool isSynced = true}) {
    return Todo(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      done: map['done'] as bool? ?? false,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      isSynced: isSynced,
    );
  }

  factory Todo.fromLocalRecord(LocalRecord record) {
    return Todo.fromMap(record.data, isSynced: record.isSynced);
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'done': done,
      };

  Todo copyWith({String? title, bool? done}) => Todo(
        id: id,
        title: title ?? this.title,
        done: done ?? this.done,
        createdAt: createdAt,
        isSynced: isSynced,
      );
}
