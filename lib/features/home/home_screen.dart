import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../shared/models/scene.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';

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
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        actions: [
          IconButton(
            tooltip: '搜索视频',
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search_rounded),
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
                  message: error.toString(),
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
    if (scenes.isEmpty) {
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
    final hero = featuredScene ?? scenes.first;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(child: _Hero(scene: hero)),
        if (continuingScenes.isNotEmpty)
          SliverToBoxAdapter(
            child: _MediaRail(
              title: '最近未看完',
              scenes: continuingScenes,
              showProgress: true,
            ),
          ),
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

class _Hero extends StatelessWidget {
  const _Hero({required this.scene});

  final Scene scene;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 500,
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
                  Color(0x44101214),
                  Color(0x11101214),
                  StashColors.background,
                ],
                stops: [0, 0.38, 0.95],
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 31,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '随机发现',
                  style: TextStyle(
                    color: StashColors.accentBright,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  scene.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 32,
                    height: 1.08,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  '${scene.durationLabel}  ·  ${scene.qualityLabel}  ·  ${scene.playCount} 次播放',
                  style: const TextStyle(
                    color: Color(0xFFD2D7D4),
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: () =>
                          context.push('/player/${scene.id}', extra: scene),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF7F8F6),
                        foregroundColor: const Color(0xFF131614),
                        minimumSize: const Size(116, 43),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('播放'),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filledTonal(
                      tooltip: '查看详情',
                      onPressed: () =>
                          context.push('/scenes/${scene.id}', extra: scene),
                      icon: const Icon(Icons.info_outline_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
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
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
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
                    child: const Text('查看全部'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          SizedBox(
            height: 198 + (MediaQuery.textScalerOf(context).scale(1) - 1) * 80,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              scrollDirection: Axis.horizontal,
              itemCount: scenes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 11),
              itemBuilder: (_, index) => SceneCard(
                scene: scenes[index],
                index: index,
                width: 230,
                showProgress: showProgress,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
