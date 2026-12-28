import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/server/server_session.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../scanning/scan_widgets.dart';
import '../../core/errors.dart';

class _SceneSort {
  const _SceneSort(this.field, this.label, this.defaultDirection);

  final String field;
  final String label;
  final String defaultDirection;
}

const _sceneSorts = <_SceneSort>[
  _SceneSort('created_at', '添加时间', 'DESC'),
  _SceneSort('title', '标题', 'ASC'),
  _SceneSort('path', '文件名 / 路径', 'ASC'),
  _SceneSort('duration', '视频时长', 'DESC'),
  _SceneSort('rating', '评分', 'DESC'),
  _SceneSort('random', '随机', 'DESC'),
  _SceneSort('organized', '整理状态', 'DESC'),
  _SceneSort('date', '场景日期', 'DESC'),
  _SceneSort('file_count', '文件数量', 'DESC'),
  _SceneSort('filesize', '文件大小', 'DESC'),
  _SceneSort('framerate', '帧率', 'DESC'),
  _SceneSort('resolution', '分辨率', 'DESC'),
  _SceneSort('bitrate', '比特率', 'DESC'),
  _SceneSort('last_played_at', '最近播放时间', 'DESC'),
  _SceneSort('resume_time', '播放进度', 'DESC'),
  _SceneSort('play_duration', '累计播放时长', 'DESC'),
  _SceneSort('play_count', '播放次数', 'DESC'),
  _SceneSort('interactive', '交互式', 'DESC'),
  _SceneSort('interactive_speed', '交互速度', 'DESC'),
  _SceneSort('perceptual_similarity', '感知相似度', 'DESC'),
  _SceneSort('performer_age', '演员年龄', 'DESC'),
  _SceneSort('studio', '工作室', 'ASC'),
  _SceneSort('file_mod_time', '文件修改时间', 'DESC'),
  _SceneSort('tag_count', '标签数量', 'DESC'),
  _SceneSort('performer_count', '演员数量', 'DESC'),
  _SceneSort('o_counter', 'O 计数', 'DESC'),
  _SceneSort('last_o_at', '最近 O 时间', 'DESC'),
  _SceneSort('group_scene_number', '片组场景编号', 'ASC'),
  _SceneSort('code', '场景编号', 'ASC'),
  _SceneSort('updated_at', '更新时间', 'DESC'),
];

String _filterLabel(LibraryFilter filter) => switch (filter) {
  LibraryFilter.all => '不限',
  LibraryFilter.unwatched => '未观看',
  LibraryFilter.ultraHd => '4K',
  LibraryFilter.long => '长片',
};

_SceneSort _sortFor(String field) => _sceneSorts.firstWhere(
  (sort) => sort.field == field,
  orElse: () => const _SceneSort('created_at', '添加时间', 'DESC'),
);

Future<void> _showSortSheet(
  BuildContext context,
  WidgetRef ref, {
  required String sort,
  required String direction,
  required String serverId,
}) async {
  final selected =
      await showModalBottomSheet<({String field, String? direction})>(
        context: context,
        isScrollControlled: true,
        builder: (context) => _SortSheet(sort: sort, direction: direction),
      );
  if (selected == null || !context.mounted) return;
  // 弹层打开期间切换服务器时丢弃旧服务器的选择。
  if (ref.read(activeServerSessionProvider)?.id != serverId) return;
  final notifier = ref.read(libraryProvider.notifier);
  if (selected.direction != null) {
    await notifier.changeSort(sort, selected.direction!);
  } else if (selected.field != sort) {
    await notifier.changeSort(
      selected.field,
      _sortFor(selected.field).defaultDirection,
    );
  }
}

class _SortSheet extends StatelessWidget {
  const _SortSheet({required this.sort, required this.direction});

  final String sort;
  final String direction;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final current = _sortFor(sort);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                '排序方式',
                style: TextStyle(
                  color: tokens.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (final option in _sceneSorts)
              _SheetOption(
                label: option.label,
                selected: option.field == sort,
                onTap: () => Navigator.pop(context, (
                  field: option.field,
                  direction: null,
                )),
              ),
            if (sort != 'random') ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                child: Text(
                  '排序方向',
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _DirectionOption(
                      label: '升序',
                      selected: direction == 'ASC',
                      onTap: () => Navigator.pop(context, (
                        field: sort,
                        direction: 'ASC',
                      )),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DirectionOption(
                      label: '降序',
                      selected: direction == 'DESC',
                      onTap: () => Navigator.pop(context, (
                        field: sort,
                        direction: 'DESC',
                      )),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                '当前：${current.label} · ${direction == 'ASC' ? '升序' : '降序'}',
                style: TextStyle(color: tokens.textTertiary, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetOption extends StatelessWidget {
  const _SheetOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? tokens.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: selected ? tokens.primary : tokens.text,
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check_rounded, size: 18, color: tokens.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DirectionOption extends StatelessWidget {
  const _DirectionOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Material(
      color: selected ? tokens.primary : tokens.surfaceMuted,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : tokens.textSecondary,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(() {
      if (_scrollController.position.extentAfter >= 700) return;
      final data = ref.read(libraryProvider).asData?.value;
      if (data != null && data.loadMoreError == null) {
        ref.read(libraryProvider.notifier).loadMore();
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryProvider);
    final notifier = ref.read(libraryProvider.notifier);
    final data = state.asData?.value;
    final filter = data?.filter ?? notifier.currentFilter;
    final sortField = data?.sort ?? notifier.currentSort;
    final direction = data?.direction ?? notifier.currentDirection;
    final selectedSort = _sortFor(sortField);
    final tokens = StashTokens.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('媒体库'),
        actions: [
          IconButton(
            tooltip: '搜索媒体库',
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final value in LibraryFilter.values) ...[
                          ChoiceChip(
                            label: Text(_filterLabel(value)),
                            selected: filter == value,
                            onSelected: (_) => notifier.changeFilter(value),
                          ),
                          if (value != LibraryFilter.values.last)
                            const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => _showSortSheet(
                    context,
                    ref,
                    sort: sortField,
                    direction: direction,
                    serverId:
                        ref.read(activeServerSessionProvider)?.id ?? '',
                  ),
                  icon: const Icon(Icons.sort_rounded, size: 16),
                  label: Text(
                    selectedSort.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: state.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: '媒体库加载失败',
                      message: friendlyError(error),
                    ),
                    TextButton(
                      onPressed: () => notifier.refresh(),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
              data: (data) {
                final scenes = data.items;
                final directionLabel = data.direction == 'ASC' ? '升序' : '降序';
                return LayoutBuilder(
                  builder: (context, constraints) {
                    final gridWidth = math.max(0.0, constraints.maxWidth - 32);
                    return RefreshIndicator(
                      onRefresh: () => notifier.refresh(),
                      child: CustomScrollView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          const SliverToBoxAdapter(
                            child: ScanStatusCard(readOnly: true),
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                              child: Row(
                                children: [
                                  Text(
                                    '${data.total} 部视频',
                                    style: TextStyle(
                                      color: tokens.textSecondary,
                                      fontSize: 11.5,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const Spacer(),
                                  Flexible(
                                    child: Text(
                                      '${data.filter == LibraryFilter.all ? '不限' : _filterLabel(data.filter)} · ${selectedSort.label} · $directionLabel',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: tokens.textTertiary,
                                        fontSize: 11.5,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (scenes.isEmpty)
                            const SliverFillRemaining(
                              child: EmptyState(
                                icon: Icons.filter_alt_off_outlined,
                                title: '没有匹配的视频',
                                message: '更换筛选条件后再试。',
                              ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                              sliver: SceneSliverGrid(
                                scenes: scenes,
                                crossAxisExtent: gridWidth,
                              ),
                            ),
                          if (data.loadMoreError != null)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  children: [
                                    Text('加载更多失败：${data.loadMoreError}'),
                                    TextButton(
                                      onPressed: () => notifier.retryLoadMore(),
                                      child: const Text('重试加载下一页'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (data.isLoadingMore)
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.all(18),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
