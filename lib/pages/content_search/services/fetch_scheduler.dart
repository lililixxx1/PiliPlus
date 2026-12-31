import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/pages/content_search/models/search_result.dart';

enum ApiFailureKind {
  none,
  riskControl,
  voucher,
  unauthorized,
  retryable,
  fatal,
}

class ScheduledApiResponse<T> {
  const ScheduledApiResponse({
    this.data,
    this.failureKind = .none,
    this.code,
    this.message,
  });

  const ScheduledApiResponse.ok(T this.data)
    : failureKind = .none,
      code = 0,
      message = null;

  const ScheduledApiResponse.failed({
    required this.failureKind,
    this.code,
    this.message,
  }) : data = null;

  final T? data;
  final ApiFailureKind failureKind;
  final int? code;
  final String? message;

  bool get isOk => failureKind == .none;
}

class FetchScheduler {
  FetchScheduler({
    int maxConcurrency = 3,
    this.requestBudget = 150,
    this.minApiInterval = const Duration(milliseconds: 350),
    this.jitterMax = const Duration(milliseconds: 250),
    this.backoffDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 15),
    ],
    this.riskCircuitThreshold = 3,
    Future<void> Function(Duration)? delay,
    int Function(int max)? nextInt,
    this.onRefreshWbiKeys,
  }) : maxConcurrency = maxConcurrency.clamp(1, 5),
       _delay = delay ?? Future<void>.delayed,
       _nextInt = nextInt ?? _defaultRandom.nextInt;

  static final math.Random _defaultRandom = math.Random();

  final int maxConcurrency;
  final int requestBudget;
  final Duration minApiInterval;
  final Duration jitterMax;
  final List<Duration> backoffDelays;
  final int riskCircuitThreshold;
  final Future<void> Function(Duration) _delay;
  final int Function(int max) _nextInt;
  final Future<void> Function()? onRefreshWbiKeys;

  int requestsUsed = 0;
  int consecutiveRiskCount = 0;
  bool circuitBroken = false;
  bool budgetExhausted = false;
  bool loginExpired = false;
  bool cancelled = false;
  ContentSearchStopReason? stopReason;

  DateTime? _nextApiSlotAt;
  Future<void> _pacingChain = Future<void>.value();

  bool get shouldStop => cancelled || circuitBroken || budgetExhausted;

  void cancel() {
    cancelled = true;
    stopReason ??= .cancelled;
  }

  Future<List<R>> runPool<T, R>(
    List<T> items,
    Future<R> Function(T item) worker,
  ) async {
    if (items.isEmpty || shouldStop) return <R>[];
    final results = List<R?>.filled(items.length, null);
    var nextIndex = 0;
    final workerCount = math.min(maxConcurrency, items.length);

    Future<void> runWorker() async {
      while (!shouldStop) {
        final idx = nextIndex++;
        if (idx >= items.length) break;
        results[idx] = await worker(items[idx]);
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));
    return results.whereType<R>().toList();
  }

  Future<ScheduledApiResponse<T>> executeApi<T>(
    Future<ScheduledApiResponse<T>> Function() call, {
    bool isCdn = false,
    bool requiresLogin = false,
  }) async {
    var attempt = 0;
    while (true) {
      if (cancelled) {
        stopReason ??= .cancelled;
        return const ScheduledApiResponse.failed(
          failureKind: .fatal,
          message: '已取消',
        );
      }
      if (circuitBroken) {
        stopReason ??= .riskControlCircuitBreaker;
        return const ScheduledApiResponse.failed(
          failureKind: .riskControl,
          message: '风控熔断已生效',
        );
      }
      if (requiresLogin && loginExpired) {
        return const ScheduledApiResponse.failed(
          failureKind: .unauthorized,
          code: -101,
          message: '登录态已失效',
        );
      }
      if (requestsUsed >= requestBudget) {
        budgetExhausted = true;
        stopReason ??= .budgetExhausted;
        return const ScheduledApiResponse.failed(
          failureKind: .fatal,
          message: '已达到请求预算上限',
        );
      }

      if (!isCdn) {
        await _acquireApiSlot();
        if (shouldStop) {
          continue;
        }
        if (requestsUsed >= requestBudget) {
          budgetExhausted = true;
          stopReason ??= .budgetExhausted;
          return const ScheduledApiResponse.failed(
            failureKind: .fatal,
            message: '已达到请求预算上限',
          );
        }
      }

      requestsUsed++;
      final ScheduledApiResponse<T> resp;
      try {
        resp = await call();
      } catch (e) {
        return ScheduledApiResponse.failed(
          failureKind: .fatal,
          message: e.toString(),
        );
      }

      switch (resp.failureKind) {
        case .none:
          consecutiveRiskCount = 0;
          return resp;

        case .voucher:
          consecutiveRiskCount++;
          circuitBroken = true;
          stopReason = .riskControlCircuitBreaker;
          return resp;

        case .unauthorized:
          loginExpired = true;
          stopReason ??= .loginExpired;
          return resp;

        case .riskControl:
          consecutiveRiskCount++;
          if (consecutiveRiskCount >= riskCircuitThreshold) {
            circuitBroken = true;
            stopReason = .riskControlCircuitBreaker;
            return resp;
          }
          if (attempt >= backoffDelays.length) {
            return resp;
          }
          if (onRefreshWbiKeys != null) {
            try {
              await onRefreshWbiKeys!();
            } catch (_) {}
          }
          final waitDuration = backoffDelays[attempt++];
          await _delay(waitDuration);
          continue;

        case .retryable:
          if (attempt >= 1) {
            return resp;
          }
          attempt++;
          await _delay(const Duration(milliseconds: 800));
          continue;

        case .fatal:
          return resp;
      }
    }
  }

  Future<void> _acquireApiSlot() {
    if (minApiInterval <= Duration.zero && jitterMax <= Duration.zero) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _pacingChain = _pacingChain.then((_) async {
      try {
        if (shouldStop) {
          completer.complete();
          return;
        }
        final now = DateTime.now();
        final slot = _nextApiSlotAt;
        if (slot != null && slot.isAfter(now)) {
          await _delay(slot.difference(now));
        }
        final jitterMs = jitterMax.inMilliseconds > 0
            ? _nextInt(jitterMax.inMilliseconds)
            : 0;
        _nextApiSlotAt = DateTime.now().add(
          minApiInterval + Duration(milliseconds: jitterMs),
        );
      } finally {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    });
    return completer.future;
  }
}
