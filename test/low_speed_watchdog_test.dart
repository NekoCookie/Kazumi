import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/download/low_speed_watchdog.dart';

void main() {
  late DateTime now;
  late int stalls;

  LowSpeedWatchdog watchdog() => LowSpeedWatchdog(
        onStall: () => stalls++,
        minBytesPerSecond: 1000,
        window: const Duration(seconds: 20),
        clock: () => now,
      );

  setUp(() {
    now = DateTime(2026, 12, 11, 1);
    stalls = 0;
  });

  test('does not judge before a full window has passed', () {
    final dog = watchdog();
    now = now.add(const Duration(seconds: 19));
    dog.check();
    expect(stalls, 0);
  });

  test('fires once when a window is below the minimum speed', () {
    final dog = watchdog();
    dog.addBytes(4900 * 20 ~/ 1000); // 约 4.9 B/s，远低于 1000 B/s
    now = now.add(const Duration(seconds: 20));
    dog.check();
    expect(stalls, 1);
    expect(dog.hasFired, isTrue);
    now = now.add(const Duration(seconds: 20));
    dog.check();
    expect(stalls, 1);
  });

  test('fires when no data arrives at all, e.g. waiting for headers', () {
    final dog = watchdog();
    now = now.add(const Duration(seconds: 25));
    dog.check();
    expect(stalls, 1);
  });

  test('a healthy window starts the next window from scratch', () {
    final dog = watchdog();
    dog.addBytes(30000);
    now = now.add(const Duration(seconds: 20));
    dog.check();
    expect(stalls, 0);

    // 下一个窗口不能吃上一个窗口的老本。
    dog.addBytes(100);
    now = now.add(const Duration(seconds: 20));
    dog.check();
    expect(stalls, 1);
  });
}
