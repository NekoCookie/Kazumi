import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/pages/download/resolve_scheduling.dart';
import 'package:kazumi/services/video_source/video_source_resolver_pool.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';
import 'package:retry/retry.dart';

void main() {
  group('ResolveRetryPolicies', () {
    const policies = ResolveRetryPolicies(
      head: RetryOptions(
        delayFactor: Duration(seconds: 1),
        randomizationFactor: 0,
        maxDelay: Duration(seconds: 6),
        maxAttempts: 5,
      ),
      normal: RetryOptions(
        delayFactor: Duration(seconds: 10),
        randomizationFactor: 0,
        maxDelay: Duration(seconds: 100),
        maxAttempts: 3,
      ),
    );

    test('head episode retries more often with shorter, capped delays', () {
      final delays = [
        for (var failures = 1; failures <= 5; failures++)
          policies.delayAfter(failures, isHead: true),
      ];
      expect(delays, [
        const Duration(seconds: 2),
        const Duration(seconds: 4),
        const Duration(seconds: 6),
        const Duration(seconds: 6),
        null,
      ]);
    });

    test('other episodes give up after their attempts are used', () {
      expect(
          policies.delayAfter(1, isHead: false), const Duration(seconds: 20));
      expect(
          policies.delayAfter(2, isHead: false), const Duration(seconds: 40));
      expect(policies.delayAfter(3, isHead: false), isNull);
    });

    test('default delays stay within the documented ranges', () {
      const defaults = ResolveRetryPolicies();
      final first = defaults.delayAfter(1, isHead: false)!;
      expect(first.inMilliseconds, inInclusiveRange(3750, 6250));
      expect(defaults.delayAfter(3, isHead: false), isNull);
      expect(defaults.delayAfter(4, isHead: true), isNotNull);
      expect(defaults.delayAfter(5, isHead: true), isNull);
    });
  });

  group('headEpisodeNumber', () {
    test('is the lowest episode still in progress', () {
      expect(
        headEpisodeNumber({
          1: DownloadStatus.completed,
          2: DownloadStatus.completed,
          3: DownloadStatus.resolving,
          4: DownloadStatus.downloading,
          5: DownloadStatus.pending,
        }),
        3,
      );
    });

    test('skips failed and paused episodes', () {
      expect(
        headEpisodeNumber({
          1: DownloadStatus.failed,
          2: DownloadStatus.paused,
          3: DownloadStatus.resolving,
        }),
        3,
      );
      expect(headEpisodeNumber({1: DownloadStatus.completed}), isNull);
    });
  });

  group('pickNextResolve', () {
    final now = DateTime(2026, 12, 11, 12);

    int? pick(List<_Req> queue) => pickNextResolve<_Req>(
          queue,
          now: now,
          notBefore: (r) => r.notBefore,
          isHead: (r) => r.head,
          isBlocked: (r) => r.blocked,
        );

    test('head request goes first even when queued last', () {
      expect(pick([_Req(), _Req(), _Req(head: true)]), 2);
    });

    test('otherwise first come, first served', () {
      expect(pick([_Req(), _Req()]), 0);
    });

    test('requests still backing off or blocked are skipped', () {
      final later = now.add(const Duration(seconds: 30));
      expect(
        pick([
          _Req(head: true, notBefore: later),
          _Req(blocked: true),
          _Req(notBefore: now),
        ]),
        2,
      );
      expect(pick([_Req(notBefore: later)]), isNull);
    });
  });

  group('VideoSourceResolverLease.holdFor', () {
    test('keeps the slot while waiting', () async {
      final pool = VideoSourceResolverPool(createService: _IdleService.new)
        ..resize(1);
      addTearDown(pool.dispose);
      final lease = pool.tryAcquire('a')!;
      final wait = lease.holdFor(const Duration(milliseconds: 50));
      expect(pool.tryAcquire('b'), isNull);
      expect(await wait, isTrue);
      pool.release(lease);
      expect(pool.tryAcquire('b'), isNotNull);
    });

    test('returns immediately when the lease is cancelled', () async {
      final pool = VideoSourceResolverPool(createService: _IdleService.new)
        ..resize(1);
      addTearDown(pool.dispose);
      final lease = pool.tryAcquire('a')!;
      final stopwatch = Stopwatch()..start();
      final wait = lease.holdFor(const Duration(seconds: 30));
      lease.cancel();
      expect(await wait, isFalse);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });
}

class _Req {
  _Req({this.head = false, this.blocked = false, this.notBefore});
  final bool head;
  final bool blocked;
  final DateTime? notBefore;
}

class _IdleService implements IVideoSourceService {
  @override
  Future<VideoSource> resolve(String episodeUrl,
          {required bool useLegacyParser,
          int offset = 0,
          Duration timeout = const Duration(seconds: 30)}) =>
      throw VideoSourceTimeoutException(timeout);

  @override
  void cancel() {}

  @override
  Future<void> dispose() async {}
}
