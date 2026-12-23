import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';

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

  void _useQuery(String value) {
    _debounce?.cancel();
    _controller.text = value;
    setState(() => _query = value);
  }

  @override
  Widget build(BuildContext context) {
    final result = _query.isEmpty
        ? null
        : ref.watch(searchControllerProvider(_query));
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 14,
        title: TextField(
          controller: _controller,
          onChanged: _onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜索视频标题或文件名',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除',
                    onPressed: _clear,
                    icon: const Icon(Icons.close_rounded),
                  ),
          ),
        ),
      ),
      body: result == null
          ? _SearchPrompt(onSelected: _useQuery)
          : result.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '搜索失败',
                message: error.toString(),
              ),
              data: (page) => page == null
                  ? _SearchPrompt(onSelected: _useQuery)
                  : _SearchResults(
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
    );
  }
}

class _SearchResults extends StatefulWidget {
  const _SearchResults({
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
    final page = widget.page;
    if (page.items.isEmpty && page.error == null) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到结果',
        message: '没有与“${widget.query}”匹配的视频。',
      );
    }
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(17, 10, 17, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '找到 ${page.total} 部视频',
                style: const TextStyle(color: StashColors.muted, fontSize: 11),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: SceneGrid(
            scenes: page.items,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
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
              child: TextButton(
                onPressed: widget.onLoadMore,
                child: const Text('加载更多'),
              ),
            ),
          ),
      ],
    );
  }
}

class _SearchPrompt extends StatelessWidget {
  const _SearchPrompt({required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.manage_search_rounded,
            size: 48,
            color: StashColors.muted,
          ),
          const SizedBox(height: 15),
          const Text(
            '搜索媒体库',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            '按标题或文件名查找全库视频',
            style: TextStyle(color: StashColors.muted),
          ),
        ],
      ),
    ),
  );
}
