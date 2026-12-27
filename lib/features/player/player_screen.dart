import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../core/network/stash_api_client.dart';
import '../../core/server/server_session.dart';
import '../../shared/models/scene.dart';
import '../../shared/models/scene_stream.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import 'player_timeline.dart';
import 'video_viewport_transform.dart';
import '../../core/errors.dart';

class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key, required this.sceneId, this.initialScene});

  final String sceneId;
  final Scene? initialScene;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(activeServerSessionProvider);
    final api = ref.watch(stashApiProvider);
    if (initialScene != null && session != null && api != null) {
      return _PlayerView(
        scene: initialScene!,
        api: api,
        apiKey: session.apiKey,
        baseUrl: session.baseUrl,
      );
    }
    return Theme(
      data: buildStashDarkTheme(),
      child: ref
          .watch(sceneProvider(sceneId))
          .when(
            loading: () => const Scaffold(
              backgroundColor: Colors.black,
              body: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => Scaffold(
              appBar: AppBar(backgroundColor: Colors.black),
              backgroundColor: Colors.black,
              body: EmptyState(
                icon: Icons.error_outline_rounded,
                title: '无法打开播放器',
                message: friendlyError(error),
              ),
            ),
            data: (scene) => scene == null || session == null || api == null
                ? const Scaffold(
                    backgroundColor: Colors.black,
                    body: EmptyState(
                      icon: Icons.hide_source_rounded,
                      title: '无法播放',
                      message: '场景或服务器连接已失效。',
                    ),
                  )
                : _PlayerView(
                    scene: scene,
                    api: api,
                    apiKey: session.apiKey,
                    baseUrl: session.baseUrl,
                  ),
          ),
    );
  }
}

class _PlayerView extends StatefulWidget {
  const _PlayerView({
    required this.scene,
    required this.api,
    required this.apiKey,
    required this.baseUrl,
  });

  final Scene scene;
  final StashApiClient api;
  final String apiKey;
  final String baseUrl;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView> {
  late VideoPlayerController _controller;
  late SceneStreamEndpoint _selectedStream;
  List<SceneStreamEndpoint> _availableStreams = const [];
  Duration _streamStartOffset = Duration.zero;
  Duration? _sliderPreviewPosition;
  bool _serverStreamsLoaded = false;
  bool _showControls = true;
  bool _initializing = true;
  bool _switchingStream = false;
  bool _fastForwarding = false;
  bool _wasPlayingBeforeFastForward = false;
  double _speedBeforeFastForward = 1;
  VideoViewportTransform _videoTransform = VideoViewportTransform.identity;
  VideoViewportTransform _gestureStartTransform =
      VideoViewportTransform.identity;
  Offset _gestureStartFocalPoint = Offset.zero;
  double _gestureStartScale = 1;
  int _gesturePointerCount = 0;
  bool _transformGestureActive = false;
  bool _showZoomIndicator = false;
  Timer? _controlsTimer;
  Timer? _zoomIndicatorTimer;
  String? _error;
  VideoPlayerController? _candidate;
  int _operation = 0;
  bool _disposed = false;
  final Set<VideoPlayerController> _released = <VideoPlayerController>{};
  Duration _lastValidPosition = Duration.zero;
  bool _wasPlaying = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _selectedStream = SceneStreamEndpoint(
      url: widget.scene.sanitizedStreamUri.toString(),
      mimeType: null,
      label: 'Direct stream',
    );
    _availableStreams = [_selectedStream];
    try {
      _controller = _createController(_selectedStream);
    } catch (_) {
      _controller = _createController(
        SceneStreamEndpoint(
          url: '${widget.baseUrl}/__invalid_media__',
          mimeType: null,
          label: 'invalid',
        ),
      );
      _error = '媒体地址不属于当前服务器，已阻止连接。';
    }
    _controller.addListener(_onPlayerChanged);
    _initialize();
    unawaited(_loadStreamOptions());
  }

  VideoPlayerController _createController(
    SceneStreamEndpoint stream, {
    Duration? startAt,
  }) {
    final raw = stream.uriAtStart(startAt ?? Duration.zero).toString();
    if (!mediaUrlBelongsToServer(raw, widget.baseUrl)) {
      throw StateError('远程媒体地址不属于当前服务器');
    }
    final sanitized = sanitizedMediaUrlString(raw, baseUrl: widget.baseUrl);
    if (sanitized.isEmpty) {
      throw StateError('媒体地址无效');
    }
    return VideoPlayerController.networkUrl(
      Uri.parse(sanitized),
      httpHeaders: {'ApiKey': widget.apiKey},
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
      if (!mounted || _disposed || operation != _operation) return;
      final resumePosition = Duration(
        seconds: widget.scene.resumeSeconds.round(),
      );
      if (resumePosition > Duration.zero) {
        await _controller.seekTo(resumePosition);
      }
      if (!mounted || _disposed || operation != _operation) return;
      await _controller.play();
    } catch (_) {
      _error = '视频流打开失败，请检查媒体文件和服务器转码状态。';
    }
    if (mounted && !_disposed && operation == _operation) {
      setState(() => _initializing = false);
      if (_error == null) _scheduleControlsHide();
      _switchToAvailableStreamIfNeeded();
    }
  }

  Future<void> _retryPlayback() async {
    if (_switchingStream) return;
    setState(() {
      _error = null;
      _initializing = true;
    });
    final previous = _controller;
    final currentPosition = _timelinePosition();
    final position = currentPosition > _lastValidPosition
        ? currentPosition
        : _lastValidPosition;
    final stream = _selectedStream;
    final operation = ++_operation;
    final next = _createController(
      stream,
      startAt: stream.supportsServerStart ? position : Duration.zero,
    );
    _candidate = next;
    try {
      await next.initialize();
      if (!mounted || _disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      if (!stream.supportsServerStart && position > Duration.zero) {
        final duration = next.value.duration;
        if (duration > Duration.zero) {
          await next.seekTo(position > duration ? duration : position);
        }
      }
      if (!mounted || _disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      await next.play();
      if (!mounted || _disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      previous.removeListener(_onPlayerChanged);
      next.addListener(_onPlayerChanged);
      setState(() {
        _controller = next;
        _streamStartOffset = stream.supportsServerStart
            ? position
            : Duration.zero;
        _initializing = false;
        _candidate = null;
      });
      await _disposeController(previous);
      _scheduleControlsHide();
    } catch (_) {
      await _discardCandidate(next);
      if (!mounted || _disposed) return;
      setState(() {
        _initializing = false;
        _error = '视频流打开失败，请检查媒体文件和服务器转码状态。';
      });
    }
  }

  Future<void> _loadStreamOptions() async {
    try {
      final streams = await widget.api.findSceneStreams(widget.scene.id);
      if (!mounted || streams.isEmpty) return;

      final uniqueStreams = <String, SceneStreamEndpoint>{};
      for (final stream in streams) {
        uniqueStreams.putIfAbsent(stream.sanitizedUrl, () => stream);
      }

      final selected = uniqueStreams.remove(_selectedStream.sanitizedUrl);
      setState(() {
        _serverStreamsLoaded = true;
        if (selected != null) _selectedStream = selected;
        _availableStreams = <SceneStreamEndpoint>[
          ?selected,
          ...uniqueStreams.values,
        ];
      });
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
      _switchStream(
        _availableStreams.first,
        autoplayIfUnavailable: failedToInitialize,
      ),
    );
  }

  String _streamLabel(SceneStreamEndpoint stream) {
    final label = stream.label.isEmpty ? 'Direct stream' : stream.label;
    return label
        .replaceAll('Direct stream', '原画直连')
        .replaceAll('Full HD (1080p)', '1080p')
        .replaceAll('4K (2160p)', '4K')
        .replaceAll('HD (720p)', '720p')
        .replaceAll('Standard (480p)', '480p')
        .replaceAll('Low (240p)', '240p');
  }

  Future<void> _switchStream(
    SceneStreamEndpoint stream, {
    bool autoplayIfUnavailable = false,
    Duration? startAt,
  }) async {
    if (_switchingStream ||
        (startAt == null &&
            stream.sanitizedUrl == _selectedStream.sanitizedUrl)) {
      return;
    }

    final previous = _controller;
    final previousValue = previous.value;
    final position = _timelinePosition(previousValue);
    final targetPosition = startAt ?? position;
    final wasPlaying = previousValue.isPlaying;
    final shouldPlay =
        wasPlaying ||
        (autoplayIfUnavailable &&
            (!previousValue.isInitialized || _error != null));
    final playbackSpeed = previousValue.playbackSpeed;
    VideoPlayerController? replacement;
    final operation = ++_operation;
    setState(() => _switchingStream = true);

    try {
      if (wasPlaying) await previous.pause();
      if (!mounted || _disposed || operation != _operation) return;
      final serverStart = stream.supportsServerStart
          ? targetPosition
          : Duration.zero;
      final next = _createController(stream, startAt: serverStart);
      replacement = next;
      _candidate = next;
      await next.initialize();
      if (!mounted || _disposed || operation != _operation) {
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
      if (!mounted || _disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }
      if (shouldPlay) await next.play();

      if (!mounted || _disposed || operation != _operation) {
        await _discardCandidate(next);
        return;
      }

      previous.removeListener(_onPlayerChanged);
      _candidate = null;
      setState(() {
        _controller = next;
        _selectedStream = stream;
        _streamStartOffset = serverStart;
        _lastValidPosition = serverStart;
        _sliderPreviewPosition = null;
        _videoTransform = VideoViewportTransform.identity;
        _switchingStream = false;
        _error = null;
      });
      next.addListener(_onPlayerChanged);
      try {
        await _disposeController(previous);
      } catch (_) {}
      _scheduleControlsHide();
    } catch (_) {
      if (replacement != null) await _discardCandidate(replacement);
      if (wasPlaying && mounted && !_disposed) await previous.play();
      if (!mounted || _disposed) return;
      setState(() => _switchingStream = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法切换到 ${_streamLabel(stream)}，已保留当前播放方式。')),
      );
    }
  }

  void _onPlayerChanged() {
    if (!mounted || _disposed) return;
    final value = _controller.value;
    if (!value.hasError && value.isInitialized) {
      final position = _timelinePosition(value);
      if (position > Duration.zero) _lastValidPosition = position;
    }
    if (value.hasError && _error == null && !_switchingStream) {
      _error = '视频播放中断，请检查媒体文件和服务器状态后重试。';
      _controlsTimer?.cancel();
    }
    if (value.isPlaying != _wasPlaying) {
      _wasPlaying = value.isPlaying;
      if (value.isPlaying) {
        if (_showControls && _error == null && !_switchingStream) {
          _scheduleControlsHide();
        }
      } else {
        // 暂停时保持控件可见，避免恢复播放前还要先点出控件。
        _controlsTimer?.cancel();
        _controlsTimer = null;
        if (!_showControls && _error == null) _showControls = true;
      }
    }
    if (!_initializing) setState(() {});
  }

  Duration _timelineDuration([VideoPlayerValue? value]) =>
      PlayerTimeline.resolvedDuration(
        sceneDurationSeconds: widget.scene.durationSeconds,
        streamDuration: (value ?? _controller.value).duration,
        streamStart: _streamStartOffset,
      );

  Duration _timelinePosition([VideoPlayerValue? value]) {
    final resolved = value ?? _controller.value;
    final total = _timelineDuration(resolved);
    final known =
        PlayerTimeline.hasKnownSceneDuration(widget.scene.durationSeconds) ||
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

  Future<void> _seekTo(Duration position) async {
    if (!_controller.value.isInitialized) return;
    final duration = _timelineDuration();
    final target = Duration(
      milliseconds: position.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    setState(() => _sliderPreviewPosition = target);
    _controlsTimer?.cancel();

    try {
      if (_selectedStream.supportsServerStart) {
        await _switchStream(_selectedStream, startAt: target);
      } else if (_controller.value.duration > Duration.zero) {
        final streamTarget = target > _controller.value.duration
            ? _controller.value.duration
            : target;
        await _controller.seekTo(streamTarget);
      } else {
        final fallback = _findServerSeekStream();
        if (fallback == null) {
          throw StateError('No server-seekable stream is available.');
        }
        await _switchStream(fallback, startAt: target);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('当前播放流暂不支持跳转。')));
      }
    } finally {
      if (mounted) {
        setState(() => _sliderPreviewPosition = null);
        _scheduleControlsHide();
      }
    }
  }

  Future<void> _seekBy(Duration offset) async {
    if (!_controller.value.isInitialized) return;
    final duration = _timelineDuration();
    await _seekTo(
      Duration(
        milliseconds:
            (_timelinePosition().inMilliseconds + offset.inMilliseconds).clamp(
              0,
              duration.inMilliseconds,
            ),
      ),
    );
  }

  void _scheduleControlsHide() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
    if (_error != null) return;
    if (_controller.value.isInitialized && !_controller.value.isPlaying) {
      return;
    }
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_fastForwarding && _controller.value.isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    if (_showControls) {
      _controlsTimer?.cancel();
      _controlsTimer = null;
      setState(() => _showControls = false);
    } else {
      setState(() => _showControls = true);
      _scheduleControlsHide();
    }
  }

  Future<void> _startFastForward() async {
    if (!_controller.value.isInitialized || _fastForwarding) return;
    final value = _controller.value;
    _wasPlayingBeforeFastForward = value.isPlaying;
    _speedBeforeFastForward = value.playbackSpeed;
    _controlsTimer?.cancel();
    setState(() => _fastForwarding = true);
    HapticFeedback.mediumImpact();
    try {
      await _controller.setPlaybackSpeed(2);
      if (!_wasPlayingBeforeFastForward) await _controller.play();
    } catch (_) {
      if (mounted) setState(() => _fastForwarding = false);
    }
  }

  Future<void> _stopFastForward() async {
    if (!_fastForwarding) return;
    setState(() => _fastForwarding = false);
    await _controller.setPlaybackSpeed(_speedBeforeFastForward);
    if (!_wasPlayingBeforeFastForward) await _controller.pause();
    _scheduleControlsHide();
  }

  void _startTransformGesture(
    ScaleStartDetails details,
    Size viewportSize,
    double videoAspectRatio,
  ) {
    if (!_controller.value.isInitialized || _error != null) return;
    _gestureStartTransform = _videoTransform.clamped(
      viewportSize: viewportSize,
      videoAspectRatio: videoAspectRatio,
    );
    _gestureStartFocalPoint = details.localFocalPoint;
    _gestureStartScale = 1;
    _gesturePointerCount = details.pointerCount;
    _transformGestureActive =
        details.pointerCount >= 2 || _gestureStartTransform.isZoomed;
    if (_transformGestureActive) {
      _beginTransformFeedback();
    }
  }

  void _updateTransformGesture(
    ScaleUpdateDetails details,
    Size viewportSize,
    double videoAspectRatio,
  ) {
    if (!_controller.value.isInitialized || _error != null) return;

    if (!_transformGestureActive) {
      if (details.pointerCount < 2) return;
      _gestureStartTransform = _videoTransform.clamped(
        viewportSize: viewportSize,
        videoAspectRatio: videoAspectRatio,
      );
      _gestureStartFocalPoint = details.localFocalPoint;
      _gestureStartScale = details.scale;
      _gesturePointerCount = details.pointerCount;
      _transformGestureActive = true;
      _beginTransformFeedback();
      return;
    }

    if (details.pointerCount != _gesturePointerCount) {
      _gestureStartTransform = _videoTransform.clamped(
        viewportSize: viewportSize,
        videoAspectRatio: videoAspectRatio,
      );
      _gestureStartFocalPoint = details.localFocalPoint;
      _gestureStartScale = details.scale;
      _gesturePointerCount = details.pointerCount;
      return;
    }

    final normalizedScale = _gestureStartScale == 0
        ? 1.0
        : details.scale / _gestureStartScale;
    setState(() {
      _videoTransform = VideoViewportTransform.fromGesture(
        start: _gestureStartTransform,
        startFocalPoint: _gestureStartFocalPoint,
        focalPoint: details.localFocalPoint,
        scaleFactor: normalizedScale,
        viewportSize: viewportSize,
        videoAspectRatio: videoAspectRatio,
      );
    });
  }

  void _beginTransformFeedback() {
    _controlsTimer?.cancel();
    _zoomIndicatorTimer?.cancel();
    if (_fastForwarding) unawaited(_stopFastForward());
    if (!_showZoomIndicator) {
      setState(() => _showZoomIndicator = true);
    }
  }

  void _endTransformGesture() {
    if (!_transformGestureActive) return;
    _transformGestureActive = false;
    _gesturePointerCount = 0;
    _zoomIndicatorTimer?.cancel();
    _zoomIndicatorTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showZoomIndicator = false);
    });
    _scheduleControlsHide();
  }

  void _resetVideoTransform() {
    _zoomIndicatorTimer?.cancel();
    setState(() {
      _videoTransform = VideoViewportTransform.identity;
      _showZoomIndicator = true;
    });
    _zoomIndicatorTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showZoomIndicator = false);
    });
    HapticFeedback.selectionClick();
    _scheduleControlsHide();
  }

  @override
  void dispose() {
    _disposed = true;
    _operation++;
    _controlsTimer?.cancel();
    _zoomIndicatorTimer?.cancel();
    final candidate = _candidate;
    _candidate = null;
    _controller.removeListener(_onPlayerChanged);
    _disposeController(_controller);
    if (candidate != null && !identical(candidate, _controller)) {
      _disposeController(candidate);
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  String _time(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final value = _controller.value;
    final viewportSize = MediaQuery.sizeOf(context);
    final videoAspectRatio = value.aspectRatio == 0
        ? 16 / 9
        : value.aspectRatio;
    final visibleTransform = _videoTransform.clamped(
      viewportSize: viewportSize,
      videoAspectRatio: videoAspectRatio,
    );
    final timelineDuration = _timelineDuration(value);
    final timelinePosition = _timelinePosition(value);
    final sliderPosition = _sliderPreviewPosition ?? timelinePosition;
    final durationMs = timelineDuration.inMilliseconds.toDouble();
    final positionMs = sliderPosition.inMilliseconds
        .clamp(0, timelineDuration.inMilliseconds)
        .toDouble();

    final tokens = StashTokens.of(context);
    return Theme(
      data: buildStashDarkTheme(),
      child: Scaffold(
        backgroundColor: tokens.playerBackground,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onScaleStart: (details) =>
              _startTransformGesture(details, viewportSize, videoAspectRatio),
          onScaleUpdate: (details) =>
              _updateTransformGesture(details, viewportSize, videoAspectRatio),
          onScaleEnd: (_) => _endTransformGesture(),
          onLongPressStart: (details) {
            if (details.localPosition.dx >= viewportSize.width * 0.55) {
              unawaited(_startFastForward());
            }
          },
          onLongPressEnd: (_) => unawaited(_stopFastForward()),
          onLongPressCancel: () => unawaited(_stopFastForward()),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRect(
                child: Transform.translate(
                  offset: visibleTransform.offset,
                  child: Transform.scale(
                    scale: visibleTransform.scale,
                    child: Center(
                      child: value.isInitialized
                          ? AspectRatio(
                              aspectRatio: videoAspectRatio,
                              child: VideoPlayer(_controller),
                            )
                          : SceneImage(
                              scene: widget.scene,
                              fit: BoxFit.contain,
                            ),
                    ),
                  ),
                ),
              ),
              if (_initializing)
                const Center(child: CircularProgressIndicator())
              else if (_switchingStream)
                const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('正在切换播放方式'),
                    ],
                  ),
                ),
              Positioned(
                top: MediaQuery.paddingOf(context).top + 54,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _showZoomIndicator ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xCC0E1816),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          child: Text(
                            '${visibleTransform.scale.toStringAsFixed(1)}x',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_fastForwarding)
                Center(
                  child: Transform.translate(
                    offset: const Offset(0, -74),
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xCC0E1816),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.fast_forward_rounded, size: 19),
                              SizedBox(width: 7),
                              Text(
                                '2 倍速播放',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              AnimatedOpacity(
                opacity: _showControls ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0xAA000000),
                          Colors.transparent,
                          Color(0xCC000000),
                        ],
                        stops: [0, 0.52, 1],
                      ),
                    ),
                    child: SafeArea(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: '返回',
                                onPressed: () => Navigator.of(context).pop(),
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              Expanded(
                                child: Text(
                                  widget.scene.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (_availableStreams.length > 1 &&
                                  !_initializing)
                                PopupMenuButton<SceneStreamEndpoint>(
                                  tooltip: '切换播放方式',
                                  enabled: !_initializing && !_switchingStream,
                                  onSelected: (stream) =>
                                      unawaited(_switchStream(stream)),
                                  itemBuilder: (_) => [
                                    for (final stream in _availableStreams)
                                      PopupMenuItem(
                                        value: stream,
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _streamLabel(stream),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (stream.sanitizedUrl ==
                                                _selectedStream.sanitizedUrl)
                                              const Icon(
                                                Icons.check_rounded,
                                                size: 18,
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.high_quality_outlined,
                                          size: 20,
                                        ),
                                        const SizedBox(width: 4),
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 110,
                                          ),
                                          child: Text(
                                            _streamLabel(_selectedStream),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (visibleTransform.isZoomed)
                                IconButton(
                                  tooltip: '恢复原始画面',
                                  onPressed: _resetVideoTransform,
                                  icon: const Icon(Icons.center_focus_strong),
                                ),
                              PopupMenuButton<double>(
                                tooltip: '播放速度',
                                initialValue: value.playbackSpeed,
                                onOpened: () => _controlsTimer?.cancel(),
                                onCanceled: _scheduleControlsHide,
                                onSelected: (speed) {
                                  _controller.setPlaybackSpeed(speed);
                                  _scheduleControlsHide();
                                },
                                itemBuilder: (_) => [
                                  for (final speed in const [
                                    0.5,
                                    1.0,
                                    1.25,
                                    1.5,
                                    2.0,
                                  ])
                                    PopupMenuItem(
                                      value: speed,
                                      child: Row(
                                        children: [
                                          Expanded(child: Text('${speed}x')),
                                          if ((value.playbackSpeed - speed)
                                                  .abs() <
                                              0.001)
                                            const Icon(
                                              Icons.check_rounded,
                                              size: 18,
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                                icon: const Icon(Icons.speed_rounded),
                              ),
                            ],
                          ),
                          const Spacer(),
                          if (value.isInitialized && _error == null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton.filledTonal(
                                  tooltip: '回退 10 秒',
                                  onPressed: () =>
                                      _seekBy(const Duration(seconds: -10)),
                                  iconSize: 29,
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size.square(54),
                                    backgroundColor: tokens.playerControl,
                                    foregroundColor: tokens.onPlayer,
                                  ),
                                  icon: const Icon(Icons.replay_10_rounded),
                                ),
                                const SizedBox(width: 20),
                                IconButton.filled(
                                  tooltip: value.isPlaying ? '暂停' : '播放',
                                  onPressed: () {
                                    if (value.isPlaying) {
                                      _controlsTimer?.cancel();
                                      _controlsTimer = null;
                                      _controller.pause();
                                    } else {
                                      _controller.play();
                                      _scheduleControlsHide();
                                    }
                                  },
                                  iconSize: 34,
                                  style: IconButton.styleFrom(
                                    backgroundColor: tokens.onPlayer,
                                    foregroundColor: tokens.playerBackground,
                                    minimumSize: const Size.square(64),
                                  ),
                                  icon: Icon(
                                    value.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                                const SizedBox(width: 20),
                                Tooltip(
                                  message: '前进 10 秒，长按 2 倍速',
                                  child: Semantics(
                                    button: true,
                                    label: '前进 10 秒，长按 2 倍速',
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () =>
                                          _seekBy(const Duration(seconds: 10)),
                                      onLongPressStart: (_) =>
                                          _startFastForward(),
                                      onLongPressEnd: (_) => _stopFastForward(),
                                      onLongPressCancel: _stopFastForward,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: tokens.playerControl,
                                          shape: BoxShape.circle,
                                        ),
                                        child: SizedBox.square(
                                          dimension: 54,
                                          child: Icon(
                                            Icons.forward_10_rounded,
                                            size: 29,
                                            color: tokens.onPlayer,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          const Spacer(),
                          if (value.isInitialized)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                              child: Row(
                                children: [
                                  Text(
                                    _time(sliderPosition),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  Expanded(
                                    child: Slider(
                                      value: durationMs <= 0 ? 0 : positionMs,
                                      max: durationMs <= 0 ? 1 : durationMs,
                                      onChangeStart: (_) =>
                                          _controlsTimer?.cancel(),
                                      onChanged: (position) => setState(
                                        () => _sliderPreviewPosition = Duration(
                                          milliseconds: position.round(),
                                        ),
                                      ),
                                      onChangeEnd: (position) => unawaited(
                                        _seekTo(
                                          Duration(
                                            milliseconds: position.round(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    _time(timelineDuration),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_error != null && !_initializing && !_switchingStream)
                Positioned.fill(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.danger),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: _retryPlayback,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('重试播放'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
