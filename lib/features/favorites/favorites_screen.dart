import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../../core/errors.dart';

class FavoritesScreen extends ConsumerStatefulWidget {
  const FavoritesScreen({super.key});

  @override
  ConsumerState<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends ConsumerState<FavoritesScreen> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter >= 600) return;
    _loadMore();
  }

  void _loadMore() {
    final state = ref.read(favoriteScenesProvider).asData?.value;
    if (state == null ||
        !state.hasMore ||
        state.loadingMore ||
        state.loadMoreError != null) {
      return;
    }
    ref.read(favoriteScenesProvider.notifier).loadMore();
  }

  void _scheduleEmptyLoadMore(FavoriteScenesState state) {
    if (state.items.isNotEmpty ||
        !state.hasMore ||
        state.loadingMore ||
        state.loadMoreError != null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoriteScenesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('收藏'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 18),
            child: Center(
              child: Text(
                favorites.asData?.value.items.isNotEmpty == true
                    ? '${favorites.asData!.value.totalIds} 部视频'
                    : '',
                style: TextStyle(
                  color: StashTokens.of(context).textTertiary,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
      body: favorites.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '收藏加载失败',
                message: friendlyError(error),
              ),
              TextButton(
                onPressed: () =>
                    ref.read(favoriteScenesProvider.notifier).retry(),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
        data: (state) => _buildData(state),
      ),
    );
  }

  Widget _buildData(FavoriteScenesState state) {
    if (state.items.isEmpty) {
      if (state.loadMoreError != null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '收藏加载失败',
                message: friendlyError(state.loadMoreError),
              ),
              TextButton(
                onPressed: () =>
                    ref.read(favoriteScenesProvider.notifier).retryLoadMore(),
                child: const Text('重试'),
              ),
            ],
          ),
        );
      }
      if (state.hasMore || state.loadingMore) {
        _scheduleEmptyLoadMore(state);
        return const Center(child: CircularProgressIndicator());
      }
      if (state.totalIds > 0) {
        return const EmptyState(
          icon: Icons.hide_source_rounded,
          title: '收藏的场景已不存在',
          message: '本地仍保留收藏记录，但服务器上找不到对应视频。',
        );
      }
      return const EmptyState(
        icon: Icons.favorite_border_rounded,
        title: '还没有收藏',
        message: '点击场景封面上的心形按钮即可收藏。',
      );
    }

    final tokens = StashTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final gridWidth = math.max(0.0, constraints.maxWidth - 32);
        return CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                child: Text(
                  '点封面上的心形可取消收藏',
                  style: TextStyle(color: tokens.textTertiary, fontSize: 11.5),
                ),
              ),
            ),
            if (state.loadMoreError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Row(
                    children: [
                      Expanded(child: Text(friendlyError(state.loadMoreError))),
                      TextButton(
                        onPressed: () => ref
                            .read(favoriteScenesProvider.notifier)
                            .retryLoadMore(),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              sliver: SceneSliverGrid(
                scenes: state.items,
                crossAxisExtent: gridWidth,
              ),
            ),
            if (state.loadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            if (state.hasMore &&
                !state.loadingMore &&
                state.loadMoreError == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                  child: Center(
                    child: TextButton(
                      onPressed: _loadMore,
                      child: const Text('加载更多'),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
