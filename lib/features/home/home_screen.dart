import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../shared/models/scene.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../../core/errors.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentScenesProvider);
    final recommended = ref.watch(recommendedScenesProvider);
    final featured = ref.watch(featuredSceneProvider);
    final continuing = ref.watch(continueWatchingProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'STASH FLOW',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 16,
            letterSpacing: 0.04,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton(
              tooltip: '搜索视频',
              onPressed: () => context.push('/search'),
              icon: const Icon(Icons.search_rounded),
              style: IconButton.styleFrom(
                backgroundColor: StashTokens.of(context).surfaceMuted,
                minimumSize: const Size.square(40),
              ),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          Future<List<Scene>> refreshContinuing() async {
            try {
              return await ref.refresh(continueWatchingProvider.future);
            } catch (_) {
              // “最近未看完”刷新失败不影响首页其他内容。
              return const <Scene>[];
            }
          }

          await Future.wait([
            ref.refresh(recentScenesProvider.future),
            ref.refresh(recommendedScenesProvider.future),
            ref.refresh(featuredSceneProvider.future),
            refreshContinuing(),
          ]);
        },
        child: recent.when(
          loading: () => const CustomScrollView(
            physics: AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          ),
          error: (error, _) => CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverFillRemaining(
                child: EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: '无法加载首页',
                  message: friendlyError(error),
                ),
              ),
            ],
          ),
          data: (page) => _HomeContent(
            scenes: page.items,
            continuingScenes: continuing.asData?.value ?? const <Scene>[],
            recommendedScenes:
                recommended.asData?.value.items ?? const <Scene>[],
            featuredScene: featured.asData?.value,
          ),
        ),
      ),
    );
  }
}

class _HomeContent extends StatelessWidget {
  const _HomeContent({
    required this.scenes,
    required this.continuingScenes,
    required this.recommendedScenes,
    required this.featuredScene,
  });

  final List<Scene> scenes;
  final List<Scene> continuingScenes;
  final List<Scene> recommendedScenes;
  final Scene? featuredScene;

  @override
  Widget build(BuildContext context) {
    if (scenes.isEmpty &&
        continuingScenes.isEmpty &&
        recommendedScenes.isEmpty &&
        featuredScene == null) {
      return const CustomScrollView(
        physics: AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            child: EmptyState(
              icon: Icons.video_library_outlined,
              title: '媒体库为空',
              message: '在 Stash Server 中扫描媒体后，下拉刷新首页。',
            ),
          ),
        ],
      );
    }
    final heroCandidates = recommendedScenes.isNotEmpty
        ? recommendedScenes
        : <Scene>[
            ?featuredScene,
            ?scenes.firstOrNull,
            ?continuingScenes.firstOrNull,
          ].take(1).toList();
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (heroCandidates.isNotEmpty)
          SliverToBoxAdapter(
            child: _HeroCarousel(scenes: heroCandidates),
          ),
        if (continuingScenes.isNotEmpty)
          SliverToBoxAdapter(
            child: _MediaRail(
              title: '最近未看完',
              scenes: continuingScenes,
              showProgress: true,
            ),
          ),
        if (scenes.isNotEmpty)
          SliverToBoxAdapter(
            child: _MediaRail(
              title: '最近添加',
              scenes: scenes.take(10).toList(),
              showAll: true,
            ),
          ),
        if (recommendedScenes.isNotEmpty)
          SliverToBoxAdapter(
            child: _MediaRail(title: '随机发现', scenes: recommendedScenes),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
      ],
    );
  }
}

/// 每 5 秒在“随机发现”场景之间轮换首页大卡片。
class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({required this.scenes});

  final List<Scene> scenes;

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

const _heroHeight = 330.0;
const _heroRadius = 24.0;

class _HeroCarouselState extends State<_HeroCarousel>
    with SingleTickerProviderStateMixin {
  static const _interval = Duration(seconds: 5);
  static const _transitionDuration = Duration(milliseconds: 520);
  // 后层卡片相对前景卡片的缩小与下移量。
  static const _stackScale = 0.94;
  static const _stackOffset = 14.0;

  Timer? _timer;
  late final AnimationController _controller;
  int _index = 0;
  int? _outgoingIndex;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _transitionDuration,
    )..addStatusListener(_handleStatus);
    _restartTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion && _outgoingIndex != null) {
      // 过渡进行中开启减弱动画时立即结束过渡，不残留旧卡片。
      _controller.stop();
      _outgoingIndex = null;
    }
    _reduceMotion = reduceMotion;
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        _outgoingIndex != null) {
      setState(() => _outgoingIndex = null);
    }
  }

  @override
  void didUpdateWidget(covariant _HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.scenes.map((s) => s.id).toList(growable: false);
    final newIds = widget.scenes.map((s) => s.id).toList(growable: false);
    final changed =
        oldIds.length != newIds.length ||
        List.generate(
          newIds.length,
          (i) => oldIds[i] != newIds[i],
        ).any((different) => different);
    if (changed) {
      _resetTransition();
      _index = 0;
      _restartTimer();
    } else if (_index >= widget.scenes.length) {
      _resetTransition();
      _index = 0;
      _restartTimer();
    }
  }

  /// 只停止并清空过渡状态，不在构建阶段改写 controller 值以免触发
  /// 子组件在 build 期间 markNeedsBuild；下一次 `_advance` 会从 0 开始。
  void _resetTransition() {
    _controller.stop();
    _outgoingIndex = null;
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (widget.scenes.length <= 1) return;
    _timer = Timer.periodic(_interval, (_) => _advance());
  }

  void _advance() {
    if (!mounted || widget.scenes.length <= 1) return;
    final next = (_index + 1) % widget.scenes.length;
    if (_reduceMotion) {
      _resetTransition();
      setState(() => _index = next);
      return;
    }
    _controller.stop();
    _controller.value = 0;
    setState(() {
      _outgoingIndex = _index;
      _index = next;
    });
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = TickerMode.valuesOf(context).enabled;
    if (active && _timer == null && widget.scenes.length > 1) {
      _restartTimer();
    } else if (!active && _timer != null) {
      _timer?.cancel();
      _timer = null;
    }
    final scenes = widget.scenes;
    if (scenes.isEmpty) return const SizedBox.shrink();
    final index = _index.clamp(0, scenes.length - 1);
    final outgoingIndex = _outgoingIndex;
    final outgoingScene =
        outgoingIndex != null && outgoingIndex >= 0 && outgoingIndex < scenes.length
        ? scenes[outgoingIndex]
        : null;
    final nextIndex = scenes.length > 1 ? (index + 1) % scenes.length : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      child: SizedBox(
        height: _heroHeight,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final progress = outgoingScene == null
                ? 1.0
                : Curves.easeOutCubic.transform(_controller.value);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // 静止时在当前卡片后方露出下一张卡片的图片层。
                if (outgoingScene == null && nextIndex != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: Transform.translate(
                          offset: const Offset(0, _stackOffset),
                          child: Transform.scale(
                            scale: _stackScale,
                            child: _HeroPreview(
                              key: const ValueKey('hero-preview'),
                              scene: scenes[nextIndex],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: Transform.translate(
                    key: const ValueKey('hero-incoming'),
                    offset: Offset(0, _stackOffset * (1 - progress)),
                    child: Transform.scale(
                      scale: _stackScale + (1 - _stackScale) * progress,
                      child: _Hero(scene: scenes[index]),
                    ),
                  ),
                ),
                if (outgoingScene != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      key: const ValueKey('hero-outgoing'),
                      child: ExcludeSemantics(
                        child: Opacity(
                          key: const ValueKey('hero-outgoing-fade'),
                          opacity: 1 - progress,
                          child: FractionalTranslation(
                            translation: Offset(-0.38 * progress, 0),
                            child: Transform.rotate(
                              angle: -0.04 * progress,
                              child: Transform.scale(
                                scale: 1 - 0.03 * progress,
                                child: _Hero(scene: outgoingScene),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 堆叠位后层只渲染封面图片，避免重复的文字、按钮与语义节点。
class _HeroPreview extends StatelessWidget {
  const _HeroPreview({super.key, required this.scene});

  final Scene scene;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(_heroRadius),
      child: SizedBox(height: _heroHeight, child: SceneImage(scene: scene)),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.scene});

  final Scene scene;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return PressableScale(
      borderRadius: BorderRadius.circular(_heroRadius),
      onTap: () => context.push('/scenes/${scene.id}', extra: scene),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_heroRadius),
        child: SizedBox(
          height: _heroHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SceneImage(scene: scene),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x000E1816),
                      Color(0x470E1816),
                      Color(0xDB0E1816),
                    ],
                    stops: [0.28, 0.56, 1],
                  ),
                ),
              ),
              Positioned(
                left: 18,
                right: 18,
                bottom: 18,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x33FFFFFF),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        child: Text(
                          '随机发现',
                          style: TextStyle(
                            color: tokens.onPlayer,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.08,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      scene.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.onPlayer,
                        fontSize: 24,
                        height: 1.22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${scene.durationLabel} · ${scene.qualityLabel} · ${scene.playCount} 次播放',
                      style: TextStyle(
                        color: tokens.onPlayer.withValues(alpha: 0.78),
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: () => context.push(
                            '/player/${scene.id}',
                            extra: scene,
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: tokens.playerBackground,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                          ),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('播放'),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: '查看详情',
                          onPressed: () => context.push(
                            '/scenes/${scene.id}',
                            extra: scene,
                          ),
                          icon: const Icon(Icons.info_outline_rounded),
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0x33FFFFFF),
                            foregroundColor: tokens.onPlayer,
                            minimumSize: const Size.square(44),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MediaRail extends ConsumerWidget {
  const _MediaRail({
    required this.title,
    required this.scenes,
    this.showProgress = false,
    this.showAll = false,
  });

  final String title;
  final List<Scene> scenes;
  final bool showProgress;
  final bool showAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = StashTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    const cardWidth = 150.0;
    final coverHeight = cardWidth * 10 / 16;
    final textHeight =
        scaler.scale(13) * 1.5 + 2 + scaler.scale(11) * 1.5 + 8 + 4;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 10, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (showAll)
                  TextButton(
                    onPressed: () {
                      ref
                          .read(libraryProvider.notifier)
                          .changeSort(
                            'created_at',
                            'DESC',
                            filter: LibraryFilter.all,
                          );
                      context.go('/library');
                    },
                    style: TextButton.styleFrom(
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('查看全部'),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: coverHeight + textHeight,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              scrollDirection: Axis.horizontal,
              itemCount: scenes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, index) => SceneCard(
                scene: scenes[index],
                index: index,
                width: cardWidth,
                showProgress: showProgress,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
