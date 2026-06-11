import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/conflict/strategies/server_wins_strategy.dart';
import 'package:supabase_flutter_ultra/src/conflict/strategies/client_wins_strategy.dart';

void main() {
  group('ServerWinsStrategy', () {
    const strategy = ServerWinsStrategy();

    test('always returns server record', () async {
      final local = {'id': '1', 'title': 'Local'};
      final server = {'id': '1', 'title': 'Server'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );

      expect(result, equals(server));
      expect(result['title'], equals('Server'));
    });
  });

  group('ClientWinsStrategy', () {
    const strategy = ClientWinsStrategy();

    test('always returns local record', () async {
      final local = {'id': '1', 'title': 'Local'};
      final server = {'id': '1', 'title': 'Server'};

      final result = await strategy.resolve(
        localRecord: local,
        serverRecord: server,
      );

      expect(result, equals(local));
      expect(result['title'], equals('Local'));
    });
  });
}
