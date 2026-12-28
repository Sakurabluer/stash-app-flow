import 'dart:async';

import '../../core/network/stash_api_client.dart';

/// Tracks playback progress for a single scene on a single server.
///
/// The tracker accumulates actual wall-clock playback time (bounded per update)
/// instead of relying on media position jumps, and serializes progress writes
/// so at most one `saveSceneActivity` request is in flight at a time.
class PlaybackActivityTracker {
  PlaybackActivityTracker({
    required this.api,
    required this.serverId,
    required this.sceneId,
    required this.durationSeconds,
    DateTime Function()? now,
    this.flushInterval = const Duration(seconds: 10),
    this.playCountThreshold = const Duration(seconds: 5),
    bool playCountAlreadyRecorded = false,
  }) : _now = now ?? DateTime.now,
       _playCountRequested = playCountAlreadyRecorded;

  final StashApiClient api;
  final String serverId;
  final String sceneId;
  final double durationSeconds;
  final Duration flushInterval;
  final Duration playCountThreshold;
  final DateTime Function() _now;

  bool _disposed = false;
  Future<void>? _flushFuture;
  Future<void>? _disposeFuture;
  int _generation = 0;
  bool _wasActive = false;
  DateTime? _lastTick;
  bool _initialized = false;
  bool _hasPlayed = false;
  bool _completedHandled = false;
  double _pendingSeconds = 0;
  double _playedSeconds = 0;
  double _resumeSeconds = 0;
  bool _dirtyResume = false;
  bool _playCountRequested;
  Timer? _retryTimer;

  static const _maxDeltaSeconds = 5.0;

  bool get initialized => _initialized;
  bool get hasPlayed => _hasPlayed;
  bool get completed => _completedHandled;
  double get resumeSeconds => _resumeSeconds;
  bool get playCountRecorded => _playCountRequested;

  /// Updates the playback state.
  ///
  /// [position] is the timeline position after [PlayerTimeline] adjustment.
  /// Moving the position (seeking) only updates the resume position; it never
  /// counts as playback time.
  void update({
    required bool initialized,
    required bool playing,
    required Duration position,
    bool completed = false,
  }) {
    if (_disposed) return;
    _initialized = _initialized || initialized;
    final active = initialized && playing && !completed;
    final now = _now();

    if (_wasActive && !_completedHandled) {
      final last = _lastTick;
      if (last != null) {
        var delta = now.difference(last).inMicroseconds / 1000000;
        if (!delta.isFinite || delta < 0) delta = 0;
        if (delta > _maxDeltaSeconds) delta = _maxDeltaSeconds;
        _pendingSeconds += delta;
        _playedSeconds += delta;
      }
    }
    _maybeRecordPlay();

    if (completed) {
      _lastTick = null;
      _wasActive = false;
      if (_completedHandled) return;
      _completedHandled = true;
      _resumeSeconds = 0;
      _dirtyResume = true;
      if (_hasPlayed) unawaited(flush());
      return;
    }

    if (initialized && !_completedHandled) {
      var seconds = position.inMicroseconds / 1000000;
      if (!seconds.isFinite || seconds < 0) seconds = 0;
      if (durationSeconds.isFinite &&
          durationSeconds > 0 &&
          seconds > durationSeconds) {
        seconds = durationSeconds;
      }
      if ((seconds - _resumeSeconds).abs() > 1e-9) {
        _resumeSeconds = seconds;
        _dirtyResume = true;
      }
    }

    if (active) {
      _hasPlayed = true;
      _lastTick = now;
      _wasActive = true;
      if (flushInterval > Duration.zero &&
          _pendingSeconds >= flushInterval.inMicroseconds / 1000000) {
        unawaited(flush());
      }
    } else {
      _lastTick = null;
      final wasActive = _wasActive;
      _wasActive = false;
      if (wasActive) unawaited(flush());
    }
  }

  void _maybeRecordPlay() {
    if (_playCountRequested || !_hasPlayed) return;
    final threshold = playCountThreshold.inMicroseconds / 1000000;
    if (_playedSeconds < threshold) return;
    _playCountRequested = true;
    unawaited(() async {
      try {
        await api.addScenePlay(sceneId);
      } catch (_) {
        // Play count failures are silent and never retried automatically.
      }
    }());
  }

  bool get _hasSendable =>
      _hasPlayed && (_pendingSeconds > 0 || _dirtyResume);

  /// Sends any uncommitted progress. Requests are serialized.
  Future<void> flush() {
    if (_disposed || !_hasPlayed) return Future<void>.value();
    final existing = _flushFuture;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _flushLoop().whenComplete(() {
      if (identical(_flushFuture, future)) _flushFuture = null;
    });
    _flushFuture = future;
    return future;
  }

  Future<void> _flushLoop() async {
    while (!_disposed) {
      if (!_hasSendable) return;
      final seconds = _pendingSeconds;
      final resume = _resumeSeconds;
      final generation = _generation;
      try {
        final saved = await api.saveSceneActivity(
          id: sceneId,
          resumeTime: resume,
          playDuration: seconds,
        );
        if (generation != _generation) return;
        if (!saved) return;
        if (seconds > 0) {
          final remaining = _pendingSeconds - seconds;
          _pendingSeconds = remaining > 0 ? remaining : 0;
        }
        if ((_resumeSeconds - resume).abs() <= 1e-9) {
          _dirtyResume = false;
        }
      } on StashApiException catch (error) {
        if (generation != _generation) return;
        if (error.requestMayHaveSucceeded) {
          // The server may have applied this increment; drop it to avoid
          // double counting while keeping the latest resume position.
          if (seconds > 0) {
            final remaining = _pendingSeconds - seconds;
            _pendingSeconds = remaining > 0 ? remaining : 0;
          }
          _dirtyResume = true;
        }
        _scheduleRetry();
        return;
      } catch (_) {
        if (generation != _generation) return;
        _scheduleRetry();
        return;
      }
    }
  }

  void _scheduleRetry() {
    if (_disposed || !_completedHandled || !_hasSendable) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 10), () {
      if (!_disposed) unawaited(flush());
    });
  }

  /// Stops tracking and fires one final progress write without waiting for UI
  /// state. The returned future completes when that write has settled; errors
  /// are swallowed.
  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) return existing;
    _retryTimer?.cancel();
    _retryTimer = null;
    final pendingFlush = _flushFuture;
    _disposed = true;
    late final Future<void> future;
    future = () async {
      if (pendingFlush != null) {
        try {
          await pendingFlush;
        } catch (_) {}
      }
      _generation++;
      if (!_hasPlayed) return;
      final seconds = _pendingSeconds;
      final resume = _resumeSeconds;
      final dirty = _dirtyResume;
      if (seconds <= 0 && !dirty) return;
      _pendingSeconds = 0;
      _dirtyResume = false;
      try {
        await api.saveSceneActivity(
          id: sceneId,
          resumeTime: resume,
          playDuration: seconds,
        );
      } catch (_) {
        // Final write is best-effort and must not surface after disposal.
      }
    }();
    _disposeFuture = future;
    return future;
  }
}
