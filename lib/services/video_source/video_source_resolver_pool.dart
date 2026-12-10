import 'dart:async';

import 'package:async/async.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';
import 'package:kazumi/services/video_source/webview_video_source_service.dart';

class VideoSourceResolverPool {
  VideoSourceResolverPool({
    this.workerLimit = 5,
    IVideoSourceService Function()? createService,
  })  : assert(workerLimit == null || workerLimit > 0),
        _createService = createService ?? WebViewVideoSourceService.new;

  /// Downloads keep their existing cap; source probing sizes its own pool
  /// to the number of sources by explicitly passing null.
  final int? workerLimit;
  final IVideoSourceService Function() _createService;
  final List<_VideoSourceResolverWorker> _workers = [];
  final Map<String, VideoSourceResolverLease> _activeLeases = {};
  int _maxWorkers = 1;

  void resize(int maxWorkers) {
    final requested = maxWorkers < 1 ? 1 : maxWorkers;
    _maxWorkers = workerLimit == null
        ? requested
        : requested.clamp(1, workerLimit!).toInt();
    _trimIdleWorkers();
  }

  VideoSourceResolverLease? tryAcquire(String key) {
    if (_activeLeases.containsKey(key)) return null;

    _trimIdleWorkers();

    var worker = _findIdleWorker();
    if (worker == null && _workers.length < _maxWorkers) {
      worker = _VideoSourceResolverWorker(_createService());
      _workers.add(worker);
    }
    if (worker == null) return null;

    worker.isBusy = true;
    final lease = VideoSourceResolverLease._(key, worker);
    _activeLeases[key] = lease;
    return lease;
  }

  bool cancel(String key) {
    final lease = _activeLeases[key];
    if (lease == null) return false;
    lease.cancel();
    return true;
  }

  void cancelAll() {
    for (final lease in _activeLeases.values.toList()) {
      lease.cancel();
    }
  }

  void release(VideoSourceResolverLease lease) {
    if (_activeLeases[lease.key] != lease) return;

    _activeLeases.remove(lease.key);
    final worker = lease._worker;
    worker.isBusy = false;

    if (lease.shouldRetire || worker.isRetired) {
      worker.retire();
      _workers.remove(worker);
      unawaited(worker.dispose());
      return;
    }

    _trimIdleWorkers();
  }

  Future<void> dispose() async {
    cancelAll();
    final workers = _workers.toList();
    _activeLeases.clear();
    _workers.clear();
    await Future.wait(workers.map((worker) => worker.dispose()));
  }

  _VideoSourceResolverWorker? _findIdleWorker() {
    for (final worker in _workers) {
      if (!worker.isBusy && !worker.isRetired) {
        return worker;
      }
    }
    return null;
  }

  void _trimIdleWorkers() {
    while (_workers.length > _maxWorkers) {
      _VideoSourceResolverWorker? idleWorker;
      for (final worker in _workers) {
        if (!worker.isBusy) {
          idleWorker = worker;
          break;
        }
      }
      if (idleWorker == null) return;

      idleWorker.retire();
      _workers.remove(idleWorker);
      unawaited(idleWorker.dispose());
    }
  }
}

class VideoSourceResolverLease {
  final String key;
  final _VideoSourceResolverWorker _worker;
  bool _isCancelled = false;
  bool _shouldRetire = false;
  CancelableOperation<void>? _pendingWait;

  VideoSourceResolverLease._(this.key, this._worker);

  bool get isCancelled => _isCancelled;
  bool get shouldRetire => _shouldRetire;

  Future<VideoSource> resolve(
    String episodeUrl, {
    required bool useLegacyParser,
    int offset = 0,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_isCancelled) {
      throw const VideoSourceCancelledException();
    }
    return _worker.resolve(
      episodeUrl,
      useLegacyParser: useLegacyParser,
      offset: offset,
      timeout: timeout,
    );
  }

  /// 持有租约等待 [delay] 后再重试，期间名额不让给别的请求。
  /// 租约被取消时立即返回 false。
  Future<bool> holdFor(Duration delay) async {
    if (_isCancelled) return false;
    final wait = CancelableOperation<void>.fromFuture(Future.delayed(delay));
    _pendingWait = wait;
    await wait.valueOrCancellation();
    if (identical(_pendingWait, wait)) _pendingWait = null;
    return !_isCancelled;
  }

  void cancel() {
    _isCancelled = true;
    _worker.cancel();
    unawaited(_pendingWait?.cancel());
  }

  void retire() {
    _shouldRetire = true;
    _worker.retire();
  }
}

class _VideoSourceResolverWorker {
  final IVideoSourceService _service;
  bool isBusy = false;
  bool isRetired = false;

  _VideoSourceResolverWorker(this._service);

  Future<VideoSource> resolve(
    String episodeUrl, {
    required bool useLegacyParser,
    int offset = 0,
    Duration timeout = const Duration(seconds: 30),
  }) {
    return _service.resolve(
      episodeUrl,
      useLegacyParser: useLegacyParser,
      offset: offset,
      timeout: timeout,
    );
  }

  void cancel() {
    _service.cancel();
  }

  void retire() {
    isRetired = true;
  }

  Future<void> dispose() {
    return _service.dispose();
  }
}
