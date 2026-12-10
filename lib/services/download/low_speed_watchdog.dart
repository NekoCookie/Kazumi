import 'dart:async';

/// 低速看门狗，思路同 curl 的 `--speed-limit` / `--speed-time`：
/// 一个 [window] 窗口内的平均速度低于 [minBytesPerSecond] 就判定连接卡住，调用 [onStall]。
///
/// 跨境线路上偶尔会有单条连接卡在几 KB/s，新开一条连接往往立刻恢复，
/// 调用方收到 [onStall] 后应断开并用断点续传重连。
class LowSpeedWatchdog {
  LowSpeedWatchdog({
    required this.onStall,
    this.minBytesPerSecond = 32 * 1024,
    this.window = const Duration(seconds: 20),
    this.checkInterval = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _windowStart = _clock();
  }

  final void Function() onStall;
  final int minBytesPerSecond;
  final Duration window;
  final Duration checkInterval;
  final DateTime Function() _clock;

  late DateTime _windowStart;
  int _bytes = 0;
  int _windowBytes = 0;
  Timer? _timer;
  bool _fired = false;

  bool get hasFired => _fired;

  /// 开始定时检查；窗口从此刻算起（包括建立连接、等待响应头的时间）。
  void start() {
    _windowStart = _clock();
    _windowBytes = _bytes;
    _timer ??= Timer.periodic(checkInterval, (_) => check());
  }

  void addBytes(int count) => _bytes += count;

  /// 检查一次；满一个窗口后判定，速度达标就开始下一个窗口。
  void check() {
    if (_fired) return;
    final now = _clock();
    final elapsed = now.difference(_windowStart);
    if (elapsed < window) return;
    final received = _bytes - _windowBytes;
    final required = minBytesPerSecond * elapsed.inMilliseconds / 1000;
    if (received < required) {
      _fired = true;
      stop();
      onStall();
      return;
    }
    _windowStart = now;
    _windowBytes = _bytes;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
