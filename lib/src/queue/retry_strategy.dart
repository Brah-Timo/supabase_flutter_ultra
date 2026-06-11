import 'package:meta/meta.dart';

/// Defines how the [QueueProcessor] schedules retries after failures.
enum RetryStrategyType {
  /// Fixed delay between every retry attempt.
  fixedDelay,

  /// Delay doubles after each failure: base, base*2, base*4, …
  exponentialBackoff,

  /// Like [exponentialBackoff] but adds random jitter to avoid thundering herd.
  exponentialBackoffWithJitter,

  /// No retries — failed operations are dropped immediately.
  noRetry,
}

/// Calculates the [Duration] to wait before the next retry attempt.
@immutable
class RetryStrategy {
  final RetryStrategyType type;

  /// Starting delay (also the fixed delay for [RetryStrategyType.fixedDelay]).
  final Duration baseDelay;

  /// Maximum delay cap for exponential strategies.
  final Duration maxDelay;

  /// Maximum number of retry attempts before the operation is dead-lettered.
  final int maxAttempts;

  const RetryStrategy({
    this.type = RetryStrategyType.exponentialBackoffWithJitter,
    this.baseDelay = const Duration(seconds: 5),
    this.maxDelay = const Duration(minutes: 5),
    this.maxAttempts = 10,
  });

  // ─────────────────── Named presets ───────────────────────────────────────

  /// Retry up to 10 times with exponential back-off + jitter, capped at 5 min.
  static const defaultStrategy = RetryStrategy();

  /// Retry 3 times with a fixed 10-second delay.
  static const conservative = RetryStrategy(
    type: RetryStrategyType.fixedDelay,
    baseDelay: Duration(seconds: 10),
    maxAttempts: 3,
  );

  /// Never retry — useful for operations the user must re-trigger manually.
  static const noRetry = RetryStrategy(
    type: RetryStrategyType.noRetry,
    maxAttempts: 0,
  );

  // ─────────────────── Calculation ─────────────────────────────────────────

  /// Returns the [DateTime] when the next attempt should be made,
  /// given that this is attempt number [attemptNumber] (1-indexed).
  ///
  /// Returns `null` when [type] is [RetryStrategyType.noRetry] or
  /// [attemptNumber] exceeds [maxAttempts].
  DateTime? nextRetryAt(int attemptNumber) {
    if (type == RetryStrategyType.noRetry) return null;
    if (attemptNumber > maxAttempts) return null;

    final delay = _calculateDelay(attemptNumber);
    return DateTime.now().add(delay);
  }

  Duration _calculateDelay(int attempt) {
    switch (type) {
      case RetryStrategyType.fixedDelay:
        return baseDelay;

      case RetryStrategyType.exponentialBackoff:
        final ms = baseDelay.inMilliseconds * _pow2(attempt - 1);
        return Duration(milliseconds: ms.clamp(0, maxDelay.inMilliseconds));

      case RetryStrategyType.exponentialBackoffWithJitter:
        final ms = baseDelay.inMilliseconds * _pow2(attempt - 1);
        final cap = ms.clamp(0, maxDelay.inMilliseconds);
        // Add up to 20% random jitter
        final jitter = (cap * 0.2 * _random()).round();
        return Duration(milliseconds: cap + jitter);

      case RetryStrategyType.noRetry:
        return Duration.zero;
    }
  }

  static int _pow2(int n) {
    if (n <= 0) return 1;
    return 1 << n; // 2^n via bit shift
  }

  /// Simple deterministic pseudo-random for jitter (avoids dart:math import).
  double _random() {
    final seed = DateTime.now().microsecondsSinceEpoch;
    return ((seed % 1000) / 1000.0);
  }

  /// Whether a given [attemptNumber] has exceeded [maxAttempts].
  bool isExhausted(int attemptNumber) => attemptNumber > maxAttempts;
}
