import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/conflict/strategies/field_level_merge_strategy.dart';

void main() {
  const strategy = FieldLevelMergeStrategy();

  group('FieldLevelMergeStrategy', () {
    test('merges non-conflicting changes from both sides', () async {
      final base = {'id': '1', 'title': 'Buy milk', 'done': false, 'notes': ''};
      final local = {'id': '1', 'title': 'Buy oat milk', 'done': false, 'notes': 'almond ok'};
      final server = {'id': '1', 'title': 'Buy milk', 'done': true, 'notes': ''};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
        baseRecord: base,
      );

      expect(result['title'], equals('Buy oat milk'), reason: 'local-only change wins');
      expect(result['done'], isTrue, reason: 'server-only change wins');
      expect(result['notes'], equals('almond ok'), reason: 'local-only change wins');
    });

    test('server wins on conflicting field (default)', () async {
      final base = {'id': '1', 'title': 'Original'};
      final local = {'id': '1', 'title': 'Local Change'};
      final server = {'id': '1', 'title': 'Server Change'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
        baseRecord: base,
      );

      expect(result['title'], equals('Server Change'));
    });

    test('local wins on conflicting field when configured', () async {
      const localWinsStrategy = FieldLevelMergeStrategy(
        fieldConflictWinner: FieldConflictWinner.local,
      );

      final base = {'id': '1', 'title': 'Original'};
      final local = {'id': '1', 'title': 'Local Change'};
      final server = {'id': '1', 'title': 'Server Change'};

      final result = await localWinsStrategy.resolve(
        localRecord: local,
        serverRecord: server,
        baseRecord: base,
      );

      expect(result['title'], equals('Local Change'));
    });

    test('server-only fields always use server value', () async {
      final base = {'id': '1', 'updated_at': '2024-01-01'};
      final local = {'id': '1', 'updated_at': '2024-01-02'};
      final server = {'id': '1', 'updated_at': '2024-01-03'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
        baseRecord: base,
      );

      expect(result['updated_at'], equals('2024-01-03'));
    });

    test('works without base record (no-base mode)', () async {
      final local = {'id': '1', 'title': 'A', 'notes': 'local'};
      final server = {'id': '1', 'title': 'B', 'done': true};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );

      // Both have 'title' → server wins by default
      expect(result['title'], equals('B'));
      // Only server has 'done' → included
      expect(result['done'], isTrue);
      // Only local has 'notes' → included
      expect(result['notes'], equals('local'));
    });
  });
}
