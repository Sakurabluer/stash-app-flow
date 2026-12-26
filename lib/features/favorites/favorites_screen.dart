import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';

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
        title: const Text('收藏', style: TextStyle(fontWeight: FontWeight.w800)),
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
                message: error.toString(),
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
                message: state.loadMoreError!,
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

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        if (state.loadMoreError != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Row(
                children: [
                  Expanded(child: Text(state.loadMoreError!)),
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
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          sliver: SceneSliverGrid(scenes: state.items),
        ),
        if (state.loadingMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        if (state.hasMore && !state.loadingMore && state.loadMoreError == null)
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
  }
}
