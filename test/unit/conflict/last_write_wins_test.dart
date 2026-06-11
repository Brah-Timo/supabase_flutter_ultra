import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/conflict/strategies/last_write_wins_strategy.dart';

void main() {
  const strategy = LastWriteWinsStrategy();

  group('LastWriteWinsStrategy', () {
    test('server wins when server is newer', () async {
      final local = {'id': '1', 'title': 'Old', 'updated_at': '2024-01-01T10:00:00Z'};
      final server = {'id': '1', 'title': 'New', 'updated_at': '2024-01-02T10:00:00Z'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );
      expect(result['title'], equals('New'));
    });

    test('local wins when local is newer', () async {
      final local = {'id': '1', 'title': 'Local Latest', 'updated_at': '2024-01-03T10:00:00Z'};
      final server = {'id': '1', 'title': 'Server', 'updated_at': '2024-01-01T10:00:00Z'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );
      expect(result['title'], equals('Local Latest'));
    });

    test('server wins on equal timestamps', () async {
      const ts = '2024-01-01T10:00:00Z';
      final local = {'id': '1', 'title': 'Local', 'updated_at': ts};
      final server = {'id': '1', 'title': 'Server', 'updated_at': ts};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );
      expect(result['title'], equals('Server'));
    });

    test('server wins when local has no timestamp', () async {
      final local = {'id': '1', 'title': 'Local'};
      final server = {'id': '1', 'title': 'Server', 'updated_at': '2024-01-01T10:00:00Z'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );
      expect(result['title'], equals('Server'));
    });

    test('local wins when server has no timestamp', () async {
      final local = {'id': '1', 'title': 'Local', 'updated_at': '2024-01-01T10:00:00Z'};
      final server = {'id': '1', 'title': 'Server'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );
      expect(result['title'], equals('Local'));
    });
  });
}
