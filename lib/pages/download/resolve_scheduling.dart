import 'package:kazumi/modules/download/download_module.dart';
import 'package:retry/retry.dart';

/// 解析视频源失败后的退避策略，延迟由 package:retry 计算（指数退避 + 抖动）。
///
/// 间隔依次约 5、10、20、40 秒（±25% 抖动）；超时本身已要等 30 秒，不再额外久等。
/// 首集（马上要看的那一集）多试几次，且重试期间不让出解析名额；
/// 其余集数放回队尾排队，顺序由队列保证，不再额外久等。
class ResolveRetryPolicies {
  const ResolveRetryPolicies({
    this.head = const RetryOptions(
      delayFactor: Duration(milliseconds: 2500), // 约 5s、10s、20s、40s
      maxDelay: Duration(seconds: 40),
      maxAttempts: 5,
    ),
    this.normal = const RetryOptions(
      delayFactor: Duration(milliseconds: 2500), // 约 5s、10s
      maxDelay: Duration(seconds: 40),
      maxAttempts: 3,
    ),
  });

  final RetryOptions head;
  final RetryOptions normal;

  /// 已经失败 [failures] 次（从 1 开始）后应等待多久；返回 null 表示不再重试。
  Duration? delayAfter(int failures, {required bool isHead}) {
    final options = isHead ? head : normal;
    if (failures < 1 || failures >= options.maxAttempts) return null;
    return options.delay(failures);
  }
}

const _inProgressStatuses = <int>{
  DownloadStatus.resolving,
  DownloadStatus.pending,
  DownloadStatus.downloading,
};

/// 一部番里编号最小、仍在进行中（解析、排队或下载中）的那一集。
///
/// 批量缓存时它就是第一集；第一集下完后顺延到下一集。
int? headEpisodeNumber(Map<int, int> statuses) {
  int? head;
  statuses.forEach((episodeNumber, status) {
    if (!_inProgressStatuses.contains(status)) return;
    if (head == null || episodeNumber < head!) head = episodeNumber;
  });
  return head;
}

/// 从解析队列里挑下一个可以开始的请求：首集优先，其余按先来后到。
///
/// [notBefore] 为退避截止时间（null 表示立即可开始），[isBlocked] 为 true 的请求跳过。
int? pickNextResolve<T>(
  List<T> queue, {
  required DateTime now,
  required DateTime? Function(T request) notBefore,
  required bool Function(T request) isHead,
  required bool Function(T request) isBlocked,
}) {
  int? firstReady;
  for (var index = 0; index < queue.length; index++) {
    final request = queue[index];
    final readyAt = notBefore(request);
    if (readyAt != null && readyAt.isAfter(now)) continue;
    if (isBlocked(request)) continue;
    if (isHead(request)) return index;
    firstReady ??= index;
  }
  return firstReady;
}
