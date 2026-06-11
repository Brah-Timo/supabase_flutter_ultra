import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/core/ultra_exceptions.dart';
import 'package:supabase_flutter_ultra/src/queue/operation_queue.dart';
import 'package:supabase_flutter_ultra/src/queue/operation_type.dart';
import 'package:supabase_flutter_ultra/src/queue/queue_persistence.dart';

void main() {
  late OperationQueue queue;

  setUp(() async {
    final persistence = QueuePersistence(db: null);
    queue = OperationQueue(persistence: persistence, maxSize: 5);
    await queue.init();
  });

  tearDown(() async => queue.dispose());

  group('OperationQueue', () {
    test('starts empty', () async {
      expect(await queue.pendingCount(), equals(0));
      expect(queue.isEmpty, isTrue);
    });

    test('enqueueInsert adds an operation', () async {
      await queue.enqueueInsert(
        table: 'todos',
        data: {'id': '1', 'title': 'Hello'},
      );
      expect(await queue.pendingCount(), equals(1));
      expect(queue.all.first.type, equals(OperationType.insert));
    });

    test('enqueueUpdate adds correct type', () async {
      await queue.enqueueUpdate(
        table: 'todos',
        data: {'id': '1', 'done': true},
      );
      expect(queue.all.first.type, equals(OperationType.update));
    });

    test('enqueueDelete adds correct type', () async {
      await queue.enqueueDelete(table: 'todos', id: '1');
      expect(queue.all.first.type, equals(OperationType.delete));
      expect(queue.all.first.data['id'], equals('1'));
    });

    test('maintains FIFO order', () async {
      await queue.enqueueInsert(table: 'todos', data: {'id': '1'});
      await queue.enqueueInsert(table: 'todos', data: {'id': '2'});
      await queue.enqueueInsert(table: 'todos', data: {'id': '3'});

      final ids = queue.all.map((op) => op.data['id']).toList();
      expect(ids, equals(['1', '2', '3']));
    });

    test('throws QueueFullException when maxSize exceeded', () async {
      for (var i = 0; i < 5; i++) {
        await queue.enqueueInsert(table: 'todos', data: {'id': '$i'});
      }
      expect(
        () => queue.enqueueInsert(table: 'todos', data: {'id': '99'}),
        throwsA(isA<QueueFullException>()),
      );
    });

    test('markCompleted removes the operation', () async {
      final opId = await queue.enqueueInsert(
        table: 'todos',
        data: {'id': '1'},
      );
      await queue.markCompleted(opId);
      expect(await queue.pendingCount(), equals(0));
    });

    test('markFailed updates retry metadata', () async {
      final opId = await queue.enqueueInsert(
        table: 'todos',
        data: {'id': '1'},
      );
      final future = DateTime.now().add(const Duration(minutes: 1));
      await queue.markFailed(opId, newRetryCount: 1, nextRetryAt: future);

      final op = queue.all.first;
      expect(op.retryCount, equals(1));
      expect(op.nextRetryAt, equals(future));
      expect(op.isReadyForRetry, isFalse);
    });

    test('clearAll empties the queue', () async {
      await queue.enqueueInsert(table: 'todos', data: {'id': '1'});
      await queue.clearAll();
      expect(queue.isEmpty, isTrue);
    });

    test('pendingCountStream emits correct counts', () async {
      final counts = <int>[];
      final sub = queue.pendingCountStream.listen(counts.add);

      await queue.enqueueInsert(table: 'todos', data: {'id': '1'});
      await queue.enqueueInsert(table: 'todos', data: {'id': '2'});

      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(counts, contains(2));
    });
  });
}
