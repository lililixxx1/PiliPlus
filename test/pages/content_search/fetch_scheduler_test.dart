import 'dart:math' as math;

import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/fetch_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('runPool respects maxConcurrency 3 and 5', () async {
    for (final limit in const [3, 5]) {
      var active = 0;
      var peak = 0;
      final scheduler = FetchScheduler(
        maxConcurrency: limit,
        minApiInterval: Duration.zero,
        jitterMax: Duration.zero,
      );
      final items = List.generate(12, (i) => i);
      final out = await scheduler.runPool<int, int>(items, (item) async {
        active++;
        peak = math.max(peak, active);
        await Future<void>.delayed(const Duration(milliseconds: 15));
        active--;
        return item * 2;
      });
      expect(out.length, 12);
      expect(peak, lessThanOrEqualTo(limit));
      expect(peak, greaterThanOrEqualTo(2));
    }
  });

  test('clamps concurrency between 1 and 5', () {
    expect(FetchScheduler(maxConcurrency: 0).maxConcurrency, 1);
    expect(FetchScheduler(maxConcurrency: 99).maxConcurrency, 5);
  });

  test('backs off and refreshes WBI keys on -412/-352 then succeeds', () async {
    final delays = <Duration>[];
    var wbiRefreshes = 0;
    var attempt = 0;

    final scheduler = FetchScheduler(
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
      backoffDelays: const [Duration(seconds: 5), Duration(seconds: 15)],
      delay: (d) async => delays.add(d),
      onRefreshWbiKeys: () async => wbiRefreshes++,
    );

    final res = await scheduler.executeApi<String>(() async {
      attempt++;
      if (attempt == 1) {
        return const ScheduledApiResponse.failed(
          failureKind: .riskControl,
          code: -412,
        );
      }
      if (attempt == 2) {
        return const ScheduledApiResponse.failed(
          failureKind: .riskControl,
          code: -352,
        );
      }
      return const ScheduledApiResponse.ok('ok');
    });

    expect(res.isOk, isTrue);
    expect(res.data, 'ok');
    expect(wbiRefreshes, 2);
    expect(delays, const [Duration(seconds: 5), Duration(seconds: 15)]);
    expect(scheduler.consecutiveRiskCount, 0);
    expect(scheduler.circuitBroken, isFalse);
  });

  test('trips circuit breaker after 3 consecutive risk control errors', () async {
    final delays = <Duration>[];
    final scheduler = FetchScheduler(
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
      backoffDelays: const [Duration(seconds: 5), Duration(seconds: 15)],
      delay: (d) async => delays.add(d),
    );

    final res = await scheduler.executeApi<String>(
      () async => const ScheduledApiResponse.failed(
        failureKind: .riskControl,
        code: -412,
      ),
    );

    expect(res.isOk, isFalse);
    expect(scheduler.circuitBroken, isTrue);
    expect(scheduler.stopReason, ContentSearchStopReason.riskControlCircuitBreaker);
    // Only 2 backoffs before the 3rd strike trips the breaker immediately.
    expect(delays.length, 2);

    // Subsequent requests short-circuit with zero additional calls.
    var called = false;
    await scheduler.executeApi<String>(() async {
      called = true;
      return const ScheduledApiResponse.ok('should-not-run');
    });
    expect(called, isFalse);
  });

  test('single v_voucher trips circuit breaker immediately without retry', () async {
    var calls = 0;
    final delays = <Duration>[];
    final scheduler = FetchScheduler(
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
      delay: (d) async => delays.add(d),
    );

    final res = await scheduler.executeApi<String>(() async {
      calls++;
      return const ScheduledApiResponse.failed(
        failureKind: .voucher,
        code: 0,
        message: 'v_voucher',
      );
    });

    expect(res.isOk, isFalse);
    expect(calls, 1);
    expect(delays, isEmpty);
    expect(scheduler.circuitBroken, isTrue);
    expect(scheduler.stopReason, ContentSearchStopReason.riskControlCircuitBreaker);
  });

  test('marks loginExpired on -101 and skips future login-required calls', () async {
    var calls = 0;
    final scheduler = FetchScheduler(
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
    );

    await scheduler.executeApi<String>(
      () async {
        calls++;
        return const ScheduledApiResponse.failed(
          failureKind: .unauthorized,
          code: -101,
        );
      },
      requiresLogin: true,
    );
    await scheduler.executeApi<String>(
      () async {
        calls++;
        return const ScheduledApiResponse.ok('x');
      },
      requiresLogin: true,
    );

    expect(calls, 1);
    expect(scheduler.loginExpired, isTrue);
    expect(scheduler.stopReason, ContentSearchStopReason.loginExpired);
  });

  test('enforces requestBudget and supports manual cancel', () async {
    final scheduler = FetchScheduler(
      requestBudget: 2,
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
    );

    await scheduler.executeApi(() async => const ScheduledApiResponse.ok(1));
    await scheduler.executeApi(() async => const ScheduledApiResponse.ok(2));
    final third = await scheduler.executeApi(
      () async => const ScheduledApiResponse.ok(3),
    );

    expect(third.isOk, isFalse);
    expect(scheduler.budgetExhausted, isTrue);
    expect(scheduler.stopReason, ContentSearchStopReason.budgetExhausted);
    expect(scheduler.requestsUsed, 2);

    final cancelScheduler = FetchScheduler(
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
    )..cancel();
    final afterCancel = await cancelScheduler.executeApi(
      () async => const ScheduledApiResponse.ok(1),
    );
    expect(afterCancel.isOk, isFalse);
    expect(cancelScheduler.stopReason, ContentSearchStopReason.cancelled);
  });
}
