import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../../core/network/stash_api_client.dart';
import '../../shared/models/scene.dart';
import '../../shared/models/scene_stream.dart';
import 'playback_activity.dart';
import 'player_timeline.dart';

String playerStreamLabel(SceneStreamEndpoint stream) {
  final label = stream.label.isEmpty ? 'Direct stream' : stream.label;
  return label
      .replaceAll('Direct stream', '原画直连')
      .replaceAll('Full HD (1080p)', '1080p')
      .replaceAll('4K (2160p)', '4K')
      .replaceAll('HD (720p)', '720p')
      .replaceAll('Standard (480p)', '480p')
      .replaceAll('Low (240p)', '240p');
}

/// Playback state machine and controller lifecycle for one scene on one server.
///
/// Does not depend on BuildContext, WidgetRef or widgets. UI-only concerns
/// (controls visibility, transform gestures, slider preview) stay in the view;
/// messages and hide-controls requests are surfaced through callbacks.
class PlayerPlaybackController extends ChangeNotifier {
  PlayerPlaybackController({
    required this.scene,
    required this.api,
    required this.apiKey,
    required this.baseUrl,
    required this.serverId,
    this.onMessage,
    this.onControlsHideRequested,
    DateTime Function()? now,
    this.flushInterval = const Duration(seconds: 10),
    this.playCountThreshold = const Duration(seconds: 5),
  }) : _now = now ?? DateTime.now,
       _tracker = PlaybackActivityTracker(
         api: api,
         serverId: serverId,
         sceneId: scene.id,
         durationSeconds: scene.durationSeconds,
         now: now ?? DateTime.now,
         flushInterval: flushInterval,
         playCountThreshold: playCountThreshold,
       ) {
    _selectedStream = SceneStreamEndpoint(
      url: scene.sanitizedStreamUri.toString(),
      mimeType: null,
      label: 'Direct stream',
    );
    _availableStreams = [_selectedStream];
    try {
      _controller = _createController(_selectedStream);
    } catch (_) {
      _controller = _createController(
        SceneStreamEndpoint(
          url: '$baseUrl/__invalid_media__',
          mimeType: null,
          label: 'invalid',
        ),
      );
      _error = '媒体地址不属于当前服务器，已阻止连接。';
    }
    _controller.addListener(_onPlayerChanged);
    _trackActivity();
    unawaited(_initialize());
    unawaited(_loadStreamOptions());
  }

  final Scene scene;
  final StashApiClient api;
  final String apiKey;
  final String baseUrl;
  final String serverId;

  /// Surfaces user-facing messages (stream switch/seek failures) to the view.
  final void Function(String message)? onMessage;

  /// Asks the view to start its controls auto-hide timer.
  final VoidCallback? onControlsHideRequested;

  final Duration flushInterval;
  final Duration playCountThreshold;
  final DateTime Function() _now;
  PlaybackActivityTracker _tracker;

  late VideoPlayerController _controller;
  late SceneStreamEndpoint _selectedStream;
  List<SceneStreamEndpoint> _availableStreams = const [];
  Duration _streamStartOffset = Duration.zero;
  bool _serverStreamsLoaded = false;
  bool _initializing = true;
  bool _switchingStream = false;
  String? _error;
  VideoPlayerController? _candidate;
  int _operation = 0;
  bool _disposed = false;
  bool _disposeStarted = false;
  final Set<VideoPlayerController> _released = <VideoPlayerController>{};
  Duration _lastValidPosition = Duration.zero;
  bool _completedHandled = false;
  int _streamRevision = 0;

  VideoPlayerController get controller => _controller;
  SceneStreamEndpoint get selectedStream => _selectedStream;
  List<SceneStreamEndpoint> get availableStreams => _availableStreams;
  bool get initializing => _initializing;
  bool get switchingStream => _switchingStream;
  bool get serverStreamsLoaded => _serverStreamsLoaded;
  String? get error => _error;
  bool get disposed => _disposed;
  bool get completed => _completedHandled;
  Duration get streamStartOffset => _streamStartOffset;
  Duration get lastValidPosition => _lastValidPosition;
  int get streamRevision => _streamRevision;

  VideoPlayerController _createController(
    SceneStreamEndpoint stream, {
    Duration? startAt,
  }) {
    final raw = stream.uriAtStart(startAt ?? Duration.zero).toString();
    if (!mediaUrlBelongsToServer(raw, baseUrl)) {
      throw StateError('远程媒体地址不属于当前服务器');
    }
    final sanitized = sanitizedMediaUrlString(raw, baseUrl: baseUrl);
    if (sanitized.isEmpty) {
      throw StateError('媒体地址无效');
    }
    return VideoPlayerController.networkUrl(
      Uri.parse(sanitized),
      httpHeaders: {'ApiKey': apiKey},
    );
  }

  Future<void> _disposeController(VideoPlayerController controller) async {
    if (!_released.add(controller)) return;
    await controller.dispose();
  }

  Future<void> _discardCandidate(VideoPlayerController controller) async {
    if (identical(_candidate, controller)) _candidate = null;
    await _disposeController(controller);
  }

  Future<void> _initialize() async {
    final operation = ++_operation;
    try {
      await _controller.initialize();
      if (_disposed || operation != _operation) return;
      final resumePosition = _initialResumePosition();
      if (resumePosition > Duration.zero) {
        await _controller.seekTo(resumePosition);
      }
      if (_disposed || operation != _operation) return;
      await _controller.play();
    } catch (_) {
      _error = '视频流打开失败，请检查媒体文件和服务器转码状态。';
    }
    if (!_disposed && operation == _operation) {
      _initializing = false;
      if (_error == null) {
        _completedHandled = false;
        _trackActivity();
        onControlsHideRequested?.call();
      }
      _notify();
      _switchToAvailableStreamIfNeeded();
    }
  }

  Duration _initialResumePosition() {
    final seconds = scene.resumeSeconds;
    if (!seconds.isFinite || seconds <= 0) return Duration.zero;
    final duration = timelineDuration();
    var resume = Duration(milliseconds: (seconds * 1000).round());
    if (duration > Duration.zero && resume > duration) {
      resume = duration;
    }
    // 已接近结尾的进度从头开始，避免进入播放器立即结束。
    if (duration > Duration.zero &&
        resume.inMilliseconds >= duration.inMilliseconds * 0.98) {
      return Duration.zero;
    }
    return resume;
  }

  Future<void> retryPlayback() async {
    if (_switchingStream || _disposed || _initializing) return;
    _error = null;
    _initializing = true;
    _notify();
    final previous = _controller;
    final currentPosition = timelinePosition();
    final position = currentPosition > _lastValidPosition
        ? currentPosition
        : _lastValidPosition;
    final stream = _selectedStream;
    final operation = ++_operation;
    VideoPlayerController? next;
    try {
      next = _createController(
        stream,
        startAt: stream.supportsServerStart ? position : Duration.zero,
      );
      _candidate = next;
      await next.initialize();
      if (_disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      if (!stream.supportsServerStart && position > Duration.zero) {
        final duration = next.value.duration;
        if (duration > Duration.zero) {
          await next.seekTo(position > duration ? duration : position);
        }
      }
      if (_disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      await next.play();
      if (_disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      previous.removeListener(_onPlayerChanged);
      next.addListener(_onPlayerChanged);
      _controller = next;
      _streamStartOffset = stream.supportsServerStart
          ? position
          : Duration.zero;
      _initializing = false;
      _completedHandled = false;
      _resetCompletedTrackerIfNeeded();
      _candidate = null;
      _streamRevision++;
      _notify();
      await _disposeController(previous);
      _trackActivity();
      onControlsHideRequested?.call();
    } catch (_) {
      if (next != null) await _discardCandidate(next);
      if (_disposed || operation != _operation) return;
      _initializing = false;
      _error = '视频流打开失败，请检查媒体文件和服务器转码状态。';
      _notify();
    }
  }

  Future<void> _loadStreamOptions() async {
    try {
      final streams = await api.findSceneStreams(scene.id);
      if (_disposed || streams.isEmpty) return;

      final uniqueStreams = <String, SceneStreamEndpoint>{};
      for (final stream in streams) {
        uniqueStreams.putIfAbsent(stream.sanitizedUrl, () => stream);
      }

      final selected = uniqueStreams.remove(_selectedStream.sanitizedUrl);
      _serverStreamsLoaded = true;
      if (selected != null) _selectedStream = selected;
      _availableStreams = <SceneStreamEndpoint>[
        ?selected,
        ...uniqueStreams.values,
      ];
      _notify();
      _switchToAvailableStreamIfNeeded();
    } catch (_) {
      // Keep direct playback available when older servers lack sceneStreams.
    }
  }

  void _switchToAvailableStreamIfNeeded() {
    if (!_serverStreamsLoaded ||
        _initializing ||
        _switchingStream ||
        _availableStreams.isEmpty ||
        _availableStreams.any(
          (stream) => stream.sanitizedUrl == _selectedStream.sanitizedUrl,
        )) {
      return;
    }

    final failedToInitialize =
        !_controller.value.isInitialized || _error != null;
    unawaited(
      switchStream(
        _availableStreams.first,
        autoplayIfUnavailable: failedToInitialize,
      ),
    );
  }

  Future<void> switchStream(
    SceneStreamEndpoint stream, {
    bool autoplayIfUnavailable = false,
    Duration? startAt,
  }) async {
    if (_disposed ||
        _switchingStream ||
        (startAt == null &&
            stream.sanitizedUrl == _selectedStream.sanitizedUrl)) {
      return;
    }

    final previous = _controller;
    final previousValue = previous.value;
    final position = timelinePosition(previousValue);
    final targetPosition = startAt ?? position;
    final wasPlaying = previousValue.isPlaying;
    final shouldPlay =
        wasPlaying ||
        (autoplayIfUnavailable &&
            (!previousValue.isInitialized || _error != null));
    final playbackSpeed = previousValue.playbackSpeed;
    VideoPlayerController? replacement;
    final operation = ++_operation;
    _switchingStream = true;
    _notify();

    try {
      if (wasPlaying) await previous.pause();
      if (_disposed || operation != _operation) return;
      final serverStart = stream.supportsServerStart
          ? targetPosition
          : Duration.zero;
      final next = _createController(stream, startAt: serverStart);
      replacement = next;
      _candidate = next;
      await next.initialize();
      if (_disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      if (targetPosition > Duration.zero && !stream.supportsServerStart) {
        if (next.value.duration <= Duration.zero) {
          throw StateError(
            'The selected stream does not expose a seekable timeline.',
          );
        }
        final seekPosition = targetPosition > next.value.duration
            ? next.value.duration
            : targetPosition;
        await next.seekTo(seekPosition);
      }
      if (playbackSpeed != 1) {
        await next.setPlaybackSpeed(playbackSpeed);
      }
      if (_disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      if (shouldPlay) await next.play();

      if (_disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }

      previous.removeListener(_onPlayerChanged);
      _candidate = null;
      _controller = next;
      _selectedStream = stream;
      _streamStartOffset = serverStart;
      _lastValidPosition = serverStart;
      _switchingStream = false;
      _error = null;
      _completedHandled = false;
      _resetCompletedTrackerIfNeeded();
      _streamRevision++;
      next.addListener(_onPlayerChanged);
      _notify();
      try {
        await _disposeController(previous);
      } catch (_) {}
      _trackActivity();
      onControlsHideRequested?.call();
    } catch (_) {
      if (replacement != null) await _discardCandidate(replacement);
      if (wasPlaying && !_disposed) await previous.play();
      if (_disposed) return;
      _switchingStream = false;
      _notify();
      onMessage?.call('无法切换到 ${playerStreamLabel(stream)}，已保留当前播放方式。');
    }
  }

  void _onPlayerChanged() {
    if (_disposed) return;
    final value = _controller.value;
    if (!value.hasError && value.isInitialized) {
      final position = timelinePosition(value);
      if (position > Duration.zero) _lastValidPosition = position;
    }
    if (value.hasError && _error == null && !_switchingStream) {
      _error = '视频播放中断，请检查媒体文件和服务器状态后重试。';
    }
    if (value.isCompleted &&
        !_initializing &&
        !_switchingStream &&
        !_completedHandled) {
      _completedHandled = true;
    } else if (!value.isCompleted && _completedHandled) {
      _completedHandled = false;
      _replaceTracker();
    }
    _trackActivity(completed: _completedHandled && value.isCompleted);
    _notify();
  }

  void _replaceTracker() {
    final previous = _tracker;
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: serverId,
      sceneId: scene.id,
      durationSeconds: scene.durationSeconds,
      now: _now,
      flushInterval: flushInterval,
      playCountThreshold: playCountThreshold,
      playCountAlreadyRecorded: previous.playCountRecorded,
    );
    _tracker = tracker;
    unawaited(previous.dispose());
  }

  void _resetCompletedTrackerIfNeeded() {
    if (_tracker.completed) _replaceTracker();
  }

  void _trackActivity({bool completed = false, bool? playingOverride}) {
    if (_disposed) return;
    final value = _controller.value;
    _tracker.update(
      initialized: value.isInitialized,
      playing: playingOverride ?? value.isPlaying,
      position: timelinePosition(value),
      completed: completed || (_completedHandled && value.isCompleted),
    );
  }

  /// Called when the app leaves the foreground; flushes progress without
  /// disposing the tracker so playback can continue when resumed.
  void flushActivity() {
    if (_disposed) return;
    _trackActivity();
    unawaited(_tracker.flush());
  }

  Duration timelineDuration([VideoPlayerValue? value]) =>
      PlayerTimeline.resolvedDuration(
        sceneDurationSeconds: scene.durationSeconds,
        streamDuration: (value ?? _controller.value).duration,
        streamStart: _streamStartOffset,
      );

  Duration timelinePosition([VideoPlayerValue? value]) {
    final resolved = value ?? _controller.value;
    final total = timelineDuration(resolved);
    final known =
        PlayerTimeline.hasKnownSceneDuration(scene.durationSeconds) ||
        resolved.duration > Duration.zero;
    return PlayerTimeline.position(
      streamPosition: resolved.position,
      streamStart: _streamStartOffset,
      duration: total,
      durationKnown: known,
    );
  }

  SceneStreamEndpoint? _findServerSeekStream() {
    final resolution =
        _selectedStream.sanitizedUri.queryParameters['resolution'];
    final candidates = _availableStreams.where((stream) {
      final path = stream.sanitizedUri.path.toLowerCase();
      return stream.supportsServerStart && path.endsWith('.mp4');
    });
    for (final stream in candidates) {
      if (stream.sanitizedUri.queryParameters['resolution'] == resolution) {
        return stream;
      }
    }
    return candidates.firstOrNull;
  }

  /// Seeks to [position] on the timeline. Returns false when the current
  /// stream cannot seek and no server-seekable stream is available.
  Future<bool> seekTo(Duration position) async {
    if (!_controller.value.isInitialized || _disposed) return false;
    final duration = timelineDuration();
    final target = Duration(
      milliseconds: position.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    try {
      if (_selectedStream.supportsServerStart) {
        await switchStream(_selectedStream, startAt: target);
      } else if (_controller.value.duration > Duration.zero) {
        final streamTarget = target > _controller.value.duration
            ? _controller.value.duration
            : target;
        await _controller.seekTo(streamTarget);
        _trackActivity();
      } else {
        final fallback = _findServerSeekStream();
        if (fallback == null) {
          throw StateError('No server-seekable stream is available.');
        }
        await switchStream(fallback, startAt: target);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> seekBy(Duration offset) async {
    if (!_controller.value.isInitialized || _disposed) return false;
    final duration = timelineDuration();
    return seekTo(
      Duration(
        milliseconds:
            (timelinePosition().inMilliseconds + offset.inMilliseconds).clamp(
              0,
              duration.inMilliseconds,
            ),
      ),
    );
  }

  Future<void> togglePlayPause() async {
    if (_disposed || !_controller.value.isInitialized) return;
    if (_controller.value.isPlaying) {
      await _controller.pause();
    } else {
      if (_completedHandled) {
        await _controller.seekTo(Duration.zero);
      }
      await _controller.play();
      onControlsHideRequested?.call();
    }
  }

  Future<void> setPlaybackSpeed(double speed) async {
    if (_disposed) return;
    await _controller.setPlaybackSpeed(speed);
  }

  void requestControlsHide() => onControlsHideRequested?.call();

  @override
  void dispose() {
    if (_disposeStarted) return;
    _disposeStarted = true;
    _trackActivity(playingOverride: false);
    _disposed = true;
    _operation++;
    unawaited(_tracker.dispose());
    final candidate = _candidate;
    _candidate = null;
    _controller.removeListener(_onPlayerChanged);
    unawaited(_disposeController(_controller));
    if (candidate != null && !identical(candidate, _controller)) {
      unawaited(_disposeController(candidate));
    }
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
