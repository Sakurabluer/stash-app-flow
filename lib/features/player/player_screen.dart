import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/errors.dart';
import '../../core/network/stash_api_client.dart';
import '../../core/server/server_session.dart';
import '../../core/settings/app_settings.dart';
import '../../shared/models/scene.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import 'playback_queue.dart';
import 'player_view.dart';

class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({
    super.key,
    required this.sceneId,
    this.initialScene,
    this.queue,
    this.now,
  });

  final String sceneId;
  final Scene? initialScene;
  final PlaybackQueueSpec? queue;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(activeServerSessionProvider);
    final api = ref.watch(stashApiProvider);
    if (initialScene != null && session != null && api != null) {
      return _PlayerHost(
        key: ValueKey('${session.id}|${initialScene!.id}'),
        scene: initialScene!,
        api: api,
        session: session,
        queue: queue,
        now: now,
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
                : _PlayerHost(
                    key: ValueKey('${session.id}|${scene.id}'),
                    scene: scene,
                    api: api,
                    session: session,
                    queue: queue,
                    now: now,
                  ),
          ),
    );
  }
}

class _PlayerHost extends ConsumerStatefulWidget {
  const _PlayerHost({
    super.key,
    required this.scene,
    required this.api,
    required this.session,
    required this.queue,
    this.now,
  });

  final Scene scene;
  final StashApiClient api;
  final ServerSession session;
  final PlaybackQueueSpec? queue;
  final DateTime Function()? now;

  @override
  ConsumerState<_PlayerHost> createState() => _PlayerHostState();
}

class _PlayerHostState extends ConsumerState<_PlayerHost> {
  PlaybackQueueController? _queue;
  ProviderContainer? _container;
  late Scene _scene;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _scene = widget.scene;
    _createQueue();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  void _createQueue() {
    final spec = widget.queue;
    if (spec == null || spec.serverId != widget.session.id) return;
    final controller = PlaybackQueueController(api: widget.api, spec: spec);
    _queue = controller;
    controller.addListener(_onQueueChanged);
  }

  void _disposeQueue() {
    final queue = _queue;
    _queue = null;
    if (queue != null) {
      queue.removeListener(_onQueueChanged);
      queue.dispose();
    }
  }

  @override
  void didUpdateWidget(covariant _PlayerHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.id != widget.session.id ||
        oldWidget.api != widget.api ||
        oldWidget.queue != widget.queue) {
      _disposeQueue();
      _scene = widget.scene;
      _createQueue();
    }
  }

  void _onQueueChanged() {
    if (!mounted) return;
    final queue = _queue;
    if (queue == null) return;
    final scene = queue.currentScene;
    if (scene.id != _scene.id) {
      final previousId = _scene.id;
      setState(() => _scene = scene);
      _invalidateAfterSwitch(previousId);
    } else {
      setState(() {});
    }
  }

  void _invalidateAfterSwitch(String previousId) {
    final container = _container;
    if (container == null) return;
    if (container.read(activeServerSessionProvider)?.id != widget.session.id) {
      return;
    }
    container.invalidate(continueWatchingProvider);
    container.invalidate(libraryProvider);
    container.invalidate(favoriteScenesProvider);
    container.invalidate(recentScenesProvider);
    container.invalidate(recommendedScenesProvider);
    container.invalidate(searchControllerProvider);
    // 仅在路线入口不是该场景时刷新旧场景详情，避免当前页面的 sceneProvider
    // 重新进入加载态并销毁播放器。
    if (previousId != widget.scene.id) {
      container.invalidate(sceneProvider(previousId));
    }
  }

  void _invalidateAfterExit() {
    final container = _container;
    if (container == null) return;
    if (container.read(activeServerSessionProvider)?.id != widget.session.id) {
      return;
    }
    container.invalidate(continueWatchingProvider);
    container.invalidate(libraryProvider);
    container.invalidate(favoriteScenesProvider);
    container.invalidate(recentScenesProvider);
    container.invalidate(recommendedScenesProvider);
    container.invalidate(searchControllerProvider);
    container.invalidate(sceneProvider(_scene.id));
  }

  Future<void> _moveQueue(Future<Scene?> Function() action) async {
    final queue = _queue;
    if (queue == null) return;
    await action();
  }

  void _onPlaybackCompleted() {
    if (!mounted) return;
    if (!ref.read(playerAutoPlayNextProvider)) return;
    final queue = _queue;
    if (queue == null ||
        queue.loading ||
        queue.error != null ||
        !queue.hasNext) {
      return;
    }
    unawaited(_moveQueue(queue.next));
  }

  @override
  void dispose() {
    _disposeQueue();
    try {
      _invalidateAfterExit();
    } catch (_) {
      // Provider scope may already be tearing down with the page.
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final autoPlayNext = ref.watch(playerAutoPlayNextProvider);
    final queue = _queue;
    return PlayerView(
      key: ValueKey('${widget.session.id}|${_scene.id}'),
      scene: _scene,
      api: widget.api,
      apiKey: widget.session.apiKey,
      baseUrl: widget.session.baseUrl,
      serverId: widget.session.id,
      queue: queue,
      queueLoading: queue?.loading ?? false,
      queueError: queue?.error,
      onPrevious: queue == null
          ? null
          : () => unawaited(_moveQueue(queue.previous)),
      onNext: queue == null ? null : () => unawaited(_moveQueue(queue.next)),
      onRetryQueue: queue == null ? null : () => unawaited(queue.retry()),
      now: widget.now,
      autoPlayNext: autoPlayNext,
      onToggleAutoPlayNext: () {
        ref.read(playerAutoPlayNextProvider.notifier).setEnabled(!autoPlayNext);
      },
      onPlaybackCompleted: _onPlaybackCompleted,
    );
  }
}
