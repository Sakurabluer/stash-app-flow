import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../../core/errors.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      if (_query.isNotEmpty) setState(() => _query = '');
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final result = _query.isEmpty
        ? null
        : ref.watch(searchControllerProvider(_query));
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 14,
        title: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => TextField(
            controller: _controller,
            onChanged: _onChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索视频标题或文件名',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: value.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除',
                      onPressed: _clear,
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
      ),
      body: result == null
          ? const _SearchPrompt()
          : result.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '搜索失败',
                message: friendlyError(error),
              ),
              data: (page) => page == null
                  ? const _SearchPrompt()
                  : _SearchResults(
                      key: ValueKey(_query),
                      query: _query,
                      page: page,
                      onLoadMore: () => ref
                          .read(searchControllerProvider(_query).notifier)
                          .loadMore(),
                      onRetry: () => ref
                          .read(searchControllerProvider(_query).notifier)
                          .retryLoadMore(),
                    ),
            ),
      backgroundColor: tokens.background,
    );
  }
}

class _SearchResults extends StatefulWidget {
  const _SearchResults({
    super.key,
    required this.query,
    required this.page,
    required this.onLoadMore,
    required this.onRetry,
  });

  final String query;
  final SearchState page;
  final VoidCallback onLoadMore;
  final VoidCallback onRetry;

  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<_SearchResults> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) widget.onLoadMore();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final page = widget.page;
    if (page.items.isEmpty && page.error == null) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到结果',
        message: '没有与“${widget.query}”匹配的视频。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final gridWidth = math.max(0.0, constraints.maxWidth - 32);
        return CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '找到 ${page.total} 部视频',
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 11.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              sliver: SceneSliverGrid(
                scenes: page.items,
                crossAxisExtent: gridWidth,
              ),
            ),
            if (page.loadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            if (page.error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text('加载失败：${page.error}'),
                      TextButton(
                        onPressed: widget.onRetry,
                        child: const Text('重试加载下一页'),
                      ),
                    ],
                  ),
                ),
              ),
            if (page.hasMore && !page.loadingMore && page.error == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                  child: Center(
                    child: TextButton(
                      onPressed: widget.onLoadMore,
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

class _SearchPrompt extends StatelessWidget {
  const _SearchPrompt();

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Icon(
                  Icons.manage_search_rounded,
                  size: 34,
                  color: tokens.primary,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '搜索媒体库',
              style: TextStyle(
                color: tokens.text,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '按标题或文件名查找全库视频',
              style: TextStyle(color: tokens.textSecondary, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
