import 'dart:async';

// In-flight HTTP cannot be undone; subsequent calls must recheck authorization.
class DesktopSyncRunner {
  DesktopSyncRunner({
    required this.canRun,
    required this.runSync,
    required this.pullCatalog,
    this.interval = const Duration(seconds: 45),
  });

  final bool Function() canRun;
  final Future<void> Function() runSync;
  final Future<void> Function() pullCatalog;
  final Duration interval;
  Timer? _timer;
  bool _busy = false;
  bool _disposed = false;
  int _generation = 0;

  void start() {
    if (_disposed || _timer != null || !canRun()) return;
    final generation = ++_generation;
    _timer = Timer.periodic(interval, (_) => unawaited(_run(generation)));
    unawaited(_run(generation));
  }

  Future<void> _run(int generation) async {
    if (_disposed || _busy || generation != _generation || !canRun()) return;
    _busy = true;
    try {
      try {
        await runSync();
      } catch (_) {
        /* Retained outbox is retried later. */
      }
      if (!_disposed && generation == _generation && canRun()) {
        try {
          await pullCatalog();
        } catch (_) {
          /* No unverified fallback. */
        }
      }
    } finally {
      _busy = false;
    }
  }

  void stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    _disposed = true;
    stop();
  }
}
