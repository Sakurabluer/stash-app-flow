import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../core/network/stash_api_client.dart';
import '../../shared/models/scene.dart';
import '../../shared/models/scene_stream.dart';
import '../../shared/widgets/scene_widgets.dart';
import 'playback_queue.dart';
import 'player_playback_controller.dart';
import 'video_viewport_transform.dart';

class PlayerView extends StatefulWidget {
  const PlayerView({
    super.key,
    required this.scene,
    required this.api,
    required this.apiKey,
    required this.baseUrl,
    required this.serverId,
    this.queue,
    this.queueLoading = false,
    this.queueError,
    this.onPrevious,
    this.onNext,
    this.onRetryQueue,
    this.now,
    this.autoPlayNext = false,
    this.onToggleAutoPlayNext,
    this.onPlaybackCompleted,
  });

  final Scene scene;
  final StashApiClient api;
  final String apiKey;
  final String baseUrl;
  final String serverId;
  final PlaybackQueueController? queue;
  final bool queueLoading;
  final String? queueError;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onRetryQueue;
  final DateTime Function()? now;
  final bool autoPlayNext;
  final VoidCallback? onToggleAutoPlayNext;
  final VoidCallback? onPlaybackCompleted;

  @override
  State<PlayerView> createState() => PlayerViewState();
}

class PlayerViewState extends State<PlayerView> with WidgetsBindingObserver {
  late PlayerPlaybackController _playback;
  Duration? _sliderPreviewPosition;
  bool _showControls = true;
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
  bool _wasPlaying = false;
  bool _wasInitializing = true;
  bool _completionReported = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startPlayback();
  }

  void _startPlayback() {
    _playback = PlayerPlaybackController(
      scene: widget.scene,
      api: widget.api,
      apiKey: widget.apiKey,
      baseUrl: widget.baseUrl,
      serverId: widget.serverId,
      now: widget.now,
      onMessage: _showMessage,
      onControlsHideRequested: _scheduleControlsHide,
    );
    _playback.addListener(_onPlaybackChanged);
    _sliderPreviewPosition = null;
    _showControls = true;
    _fastForwarding = false;
    _wasPlayingBeforeFastForward = false;
    _speedBeforeFastForward = 1;
    _videoTransform = VideoViewportTransform.identity;
    _gestureStartTransform = VideoViewportTransform.identity;
    _transformGestureActive = false;
    _showZoomIndicator = false;
    _wasPlaying = false;
    _wasInitializing = true;
    _completionReported = false;
  }

  void _stopPlayback() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
    _zoomIndicatorTimer?.cancel();
    _zoomIndicatorTimer = null;
    _playback.removeListener(_onPlaybackChanged);
    _playback.dispose();
  }

  @override
  void didUpdateWidget(covariant PlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        widget.scene.id != oldWidget.scene.id ||
        widget.serverId != oldWidget.serverId ||
        widget.api != oldWidget.api ||
        widget.apiKey != oldWidget.apiKey ||
        widget.baseUrl != oldWidget.baseUrl;
    if (changed) {
      _stopPlayback();
      _startPlayback();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _playback.flushActivity();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopPlayback();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _onPlaybackChanged() {
    if (!mounted || _playback.disposed) return;
    final value = _playback.controller.value;
    if (value.hasError && _playback.error != null) {
      _controlsTimer?.cancel();
      _controlsTimer = null;
    }
    if (value.isPlaying != _wasPlaying) {
      _wasPlaying = value.isPlaying;
      if (value.isPlaying) {
        if (_showControls &&
            _playback.error == null &&
            !_playback.switchingStream) {
          _scheduleControlsHide();
        }
      } else {
        // 暂停时保持控件可见，避免恢复播放前还要先点出控件。
        _controlsTimer?.cancel();
        _controlsTimer = null;
        if (!_showControls && _playback.error == null) _showControls = true;
      }
    }
    if (!value.isCompleted) _completionReported = false;
    if (_playback.completed &&
        value.isCompleted &&
        !_completionReported &&
        !_playback.switchingStream &&
        _playback.error == null) {
      _completionReported = true;
      widget.onPlaybackCompleted?.call();
    }
    final initializing = _playback.initializing;
    if (!initializing || _wasInitializing != initializing) {
      _wasInitializing = initializing;
      setState(() {});
    }
  }

  void _scheduleControlsHide() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
    if (!mounted || _playback.disposed) return;
    if (_playback.error != null) return;
    final value = _playback.controller.value;
    if (value.isInitialized && !value.isPlaying) return;
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          !_playback.disposed &&
          !_fastForwarding &&
          _playback.controller.value.isPlaying) {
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

  Future<void> _seekTo(Duration position) async {
    if (!_playback.controller.value.isInitialized) return;
    final duration = _playback.timelineDuration();
    final target = Duration(
      milliseconds: position.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    setState(() => _sliderPreviewPosition = target);
    _controlsTimer?.cancel();
    final ok = await _playback.seekTo(target);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前播放流暂不支持跳转。')));
    }
    setState(() => _sliderPreviewPosition = null);
    _scheduleControlsHide();
  }

  Future<void> _seekBy(Duration offset) async {
    if (!_playback.controller.value.isInitialized) return;
    final duration = _playback.timelineDuration();
    await _seekTo(
      Duration(
        milliseconds:
            (_playback.timelinePosition().inMilliseconds +
                    offset.inMilliseconds)
                .clamp(0, duration.inMilliseconds),
      ),
    );
  }

  Future<void> _startFastForward() async {
    if (!_playback.controller.value.isInitialized || _fastForwarding) return;
    final value = _playback.controller.value;
    _wasPlayingBeforeFastForward = value.isPlaying;
    _speedBeforeFastForward = value.playbackSpeed;
    _controlsTimer?.cancel();
    setState(() => _fastForwarding = true);
    HapticFeedback.mediumImpact();
    try {
      await _playback.setPlaybackSpeed(2);
      if (!_wasPlayingBeforeFastForward) {
        await _playback.controller.play();
      }
    } catch (_) {
      if (mounted) setState(() => _fastForwarding = false);
    }
  }

  Future<void> _stopFastForward() async {
    if (!_fastForwarding) return;
    setState(() => _fastForwarding = false);
    await _playback.setPlaybackSpeed(_speedBeforeFastForward);
    if (!_wasPlayingBeforeFastForward) {
      await _playback.controller.pause();
    }
    _scheduleControlsHide();
  }

  void _startTransformGesture(
    ScaleStartDetails details,
    Size viewportSize,
    double videoAspectRatio,
  ) {
    if (!_playback.controller.value.isInitialized || _playback.error != null) {
      return;
    }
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
    if (!_playback.controller.value.isInitialized || _playback.error != null) {
      return;
    }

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

  String _time(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _playback.controller;
    final value = controller.value;
    final viewportSize = MediaQuery.sizeOf(context);
    final videoAspectRatio = value.aspectRatio == 0
        ? 16 / 9
        : value.aspectRatio;
    final visibleTransform = _videoTransform.clamped(
      viewportSize: viewportSize,
      videoAspectRatio: videoAspectRatio,
    );
    final timelineDuration = _playback.timelineDuration(value);
    final timelinePosition = _playback.timelinePosition(value);
    final sliderPosition = _sliderPreviewPosition ?? timelinePosition;
    final durationMs = timelineDuration.inMilliseconds.toDouble();
    final positionMs = sliderPosition.inMilliseconds
        .clamp(0, timelineDuration.inMilliseconds)
        .toDouble();
    final error = _playback.error;
    final initializing = _playback.initializing;
    final switchingStream = _playback.switchingStream;
    final queue = widget.queue;
    final queueBusy = widget.queueLoading;
    final canPrevious =
        queue != null && queue.hasPrevious && !queueBusy && !switchingStream;
    final canNext =
        queue != null && queue.hasNext && !queueBusy && !switchingStream;

    const tokens = StashTokens.dark;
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
                              child: VideoPlayer(
                                key: ValueKey(_playback.streamRevision),
                                controller,
                              ),
                            )
                          : SceneImage(
                              scene: widget.scene,
                              fit: BoxFit.contain,
                            ),
                    ),
                  ),
                ),
              ),
              if (initializing)
                const Center(child: CircularProgressIndicator())
              else if (switchingStream)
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
                              PopupMenuButton<bool>(
                                tooltip: '自动连播',
                                onOpened: () => _controlsTimer?.cancel(),
                                onCanceled: _scheduleControlsHide,
                                onSelected: (_) {
                                  widget.onToggleAutoPlayNext?.call();
                                  _scheduleControlsHide();
                                },
                                itemBuilder: (_) => [
                                  CheckedPopupMenuItem<bool>(
                                    value: true,
                                    checked: widget.autoPlayNext,
                                    child: const Text('自动连播'),
                                  ),
                                ],
                                icon: Icon(
                                  Icons.playlist_play_rounded,
                                  color: widget.autoPlayNext
                                      ? tokens.progress
                                      : null,
                                ),
                              ),
                              if (_playback.availableStreams.length > 1 &&
                                  !initializing)
                                PopupMenuButton<SceneStreamEndpoint>(
                                  tooltip: '切换播放方式',
                                  enabled: !initializing && !switchingStream,
                                  onSelected: (stream) =>
                                      unawaited(_playback.switchStream(stream)),
                                  itemBuilder: (_) => [
                                    for (final stream
                                        in _playback.availableStreams)
                                      PopupMenuItem(
                                        value: stream,
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                playerStreamLabel(stream),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (stream.sanitizedUrl ==
                                                _playback
                                                    .selectedStream
                                                    .sanitizedUrl)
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
                                            playerStreamLabel(
                                              _playback.selectedStream,
                                            ),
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
                                  unawaited(_playback.setPlaybackSpeed(speed));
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
                          if (value.isInitialized && error == null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (queue != null) ...[
                                  IconButton.filledTonal(
                                    tooltip: '上一部',
                                    onPressed: canPrevious
                                        ? widget.onPrevious
                                        : null,
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size.square(44),
                                      padding: EdgeInsets.zero,
                                      backgroundColor: tokens.playerControl,
                                      foregroundColor: tokens.onPlayer,
                                      disabledBackgroundColor: const Color(
                                        0x0DF7FAF9,
                                      ),
                                      disabledForegroundColor: const Color(
                                        0x4DF7FAF9,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.skip_previous_rounded,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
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
                                const SizedBox(width: 12),
                                IconButton.filled(
                                  tooltip: value.isPlaying ? '暂停' : '播放',
                                  onPressed: () {
                                    if (value.isPlaying) {
                                      _controlsTimer?.cancel();
                                      _controlsTimer = null;
                                    }
                                    unawaited(_playback.togglePlayPause());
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
                                const SizedBox(width: 12),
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
                                if (queue != null) ...[
                                  const SizedBox(width: 8),
                                  IconButton.filledTonal(
                                    tooltip: '下一部',
                                    onPressed: canNext ? widget.onNext : null,
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size.square(44),
                                      padding: EdgeInsets.zero,
                                      backgroundColor: tokens.playerControl,
                                      foregroundColor: tokens.onPlayer,
                                      disabledBackgroundColor: const Color(
                                        0x0DF7FAF9,
                                      ),
                                      disabledForegroundColor: const Color(
                                        0x4DF7FAF9,
                                      ),
                                    ),
                                    icon: const Icon(Icons.skip_next_rounded),
                                  ),
                                ],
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
              if (error != null && !initializing && !switchingStream)
                Positioned.fill(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            error,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.danger),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () =>
                                unawaited(_playback.retryPlayback()),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('重试播放'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (queue != null &&
                  (widget.queueLoading || widget.queueError != null))
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 56,
                  left: 16,
                  right: 16,
                  child: Material(
                    color: const Color(0xE61C2C29),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: widget.queueLoading
                          ? const Row(
                              children: [
                                SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Expanded(child: Text('正在加载队列…')),
                              ],
                            )
                          : Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '队列加载失败：${widget.queueError}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                TextButton(
                                  onPressed: widget.onRetryQueue,
                                  child: const Text('重试'),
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
