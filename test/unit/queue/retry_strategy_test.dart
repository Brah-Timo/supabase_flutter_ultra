import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter_ultra/src/queue/retry_strategy.dart';

void main() {
  group('RetryStrategy', () {
    group('fixedDelay', () {
      const strategy = RetryStrategy(
        type: RetryStrategyType.fixedDelay,
        baseDelay: Duration(seconds: 10),
        maxAttempts: 3,
      );

      test('returns a time in the future for valid attempts', () {
        final next = strategy.nextRetryAt(1);
        expect(next, isNotNull);
        expect(next!.isAfter(DateTime.now()), isTrue);
      });

      test('returns null when attempts exceeded', () {
        expect(strategy.nextRetryAt(4), isNull);
      });

      test('isExhausted returns true when over limit', () {
        expect(strategy.isExhausted(4), isTrue);
        expect(strategy.isExhausted(3), isFalse);
      });
    });

    group('exponentialBackoff', () {
      const strategy = RetryStrategy(
        type: RetryStrategyType.exponentialBackoff,
        baseDelay: Duration(seconds: 1),
        maxDelay: Duration(seconds: 60),
        maxAttempts: 10,
      );

      test('delay increases with each attempt', () {
        final t1 = strategy.nextRetryAt(1);
        final t2 = strategy.nextRetryAt(2);
        final t3 = strategy.nextRetryAt(3);

        expect(t2!.difference(DateTime.now()),
            greaterThan(t1!.difference(DateTime.now())));
        expect(t3!.difference(DateTime.now()),
            greaterThan(t2.difference(DateTime.now())));
      });

      test('delay is capped at maxDelay', () {
        final highAttempt = strategy.nextRetryAt(20);
        expect(
          highAttempt!.difference(DateTime.now()).inSeconds,
          lessThanOrEqualTo(60 + 5), // small tolerance
        );
      });
    });

    group('noRetry', () {
      const strategy = RetryStrategy.noRetry;

      test('always returns null', () {
        expect(strategy.nextRetryAt(1), isNull);
        expect(strategy.nextRetryAt(0), isNull);
      });

      test('isExhausted is immediately true', () {
        expect(strategy.isExhausted(1), isTrue);
      });
    });
  });
}
