import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Generates unique IDs suitable for offline-first records.
///
/// Uses UUID v4 (random) by default for broad compatibility.
/// In offline-first apps, locally generated IDs must be globally unique
/// so they don't clash with server-generated IDs on sync.
class IdGenerator {
  const IdGenerator._();

  /// Generates a UUID v4 (random, globally unique).
  ///
  /// Example: `'550e8400-e29b-41d4-a716-446655440000'`
  static String uuid4() => _uuid.v4();

  /// Generates a UUID v7 (time-ordered, globally unique).
  ///
  /// Lexicographically sortable — better for use as primary keys
  /// in databases that benefit from INSERT ordering (e.g. B-Tree indexes).
  ///
  /// Example: `'018f3c2a-7d8e-7000-8000-abc123456789'`
  static String uuid7() {
    // uuid package v4+ supports v7
    try {
      return _uuid.v7();
    } catch (_) {
      // Fallback for older uuid package versions
      return _uuid.v4();
    }
  }

  /// Generates a short, human-readable local ID.
  ///
  /// NOT globally unique — only for display purposes.
  /// Format: `"local_1716123456789"`
  static String localId() =>
      'local_${DateTime.now().millisecondsSinceEpoch}';

  /// Returns `true` if [id] was generated locally (starts with `'local_'`).
  static bool isLocalId(String id) => id.startsWith('local_');
}
