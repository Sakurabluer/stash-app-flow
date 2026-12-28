import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/server/server_session.dart';
import '../../shared/models/scene.dart';
import '../../shared/models/tag_media.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/image_widgets.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../../shared/widgets/zoomable_image_viewport.dart';
import '../../core/errors.dart';

class TagListScreen extends ConsumerStatefulWidget {
  const TagListScreen({super.key, required this.sceneCategoriesOnly});

  final bool sceneCategoriesOnly;

  @override
  ConsumerState<TagListScreen> createState() => _TagListScreenState();
}

class _TagListScreenState extends ConsumerState<TagListScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final tags = ref.watch(tagsProvider);
    final title = widget.sceneCategoriesOnly ? '视频标签' : '标签';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchController,
              builder: (context, value, _) => TextField(
                controller: _searchController,
                onChanged: (next) => setState(() => _query = next),
                decoration: InputDecoration(
                  hintText: '搜索$title',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: value.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
          ),
          Expanded(
            child: tags.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '$title加载失败',
                message: friendlyError(error),
              ),
              data: (values) {
                final normalizedQuery = _query.trim().toLowerCase();
                final filtered = values
                    .where((tag) {
                      if (widget.sceneCategoriesOnly && tag.sceneCount == 0) {
                        return false;
                      }
                      return normalizedQuery.isEmpty ||
                          tag.name.toLowerCase().contains(normalizedQuery);
                    })
                    .toList(growable: false);
                if (filtered.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: () => ref.refresh(tagsProvider.future),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                          height: 420,
                          child: EmptyState(
                            icon: Icons.sell_outlined,
                            title: normalizedQuery.isEmpty
                                ? '暂无$title'
                                : '没有匹配的标签',
                            message: normalizedQuery.isEmpty
                                ? '在 Stash Server 中为媒体添加标签后会显示在这里。'
                                : '更换关键词后再试。',
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () => ref.refresh(tagsProvider.future),
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final tag = filtered[index];
                      return Material(
                        color: tokens.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: tokens.outlineSoft),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => context.push(
                            '/tags/${tag.id}',
                            extra: TagBrowseArguments(
                              tag: tag,
                              scenesOnly: widget.sceneCategoriesOnly,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            child: Row(
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: tokens.surfaceMuted,
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: SizedBox.square(
                                    dimension: 36,
                                    child: Icon(
                                      widget.sceneCategoriesOnly
                                          ? Icons.movie_filter_outlined
                                          : Icons.sell_outlined,
                                      size: 19,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tag.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: tokens.text,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        widget.sceneCategoriesOnly
                                            ? '${tag.sceneCount} 个视频'
                                            : '${tag.sceneCount} 个视频 · ${tag.imageCount} 张图片',
                                        style: TextStyle(
                                          color: tokens.textTertiary,
                                          fontSize: 11.5,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 20,
                                  color: tokens.textTertiary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class TagBrowseArguments {
  const TagBrowseArguments({required this.tag, required this.scenesOnly});

  final MediaTag tag;
  final bool scenesOnly;
}

enum _MediaKind { scenes, images }

class TagMediaScreen extends ConsumerStatefulWidget {
  const TagMediaScreen({
    super.key,
    required this.tagId,
    required this.tagName,
    required this.scenesOnly,
  });

  final String tagId;
  final String tagName;
  final bool scenesOnly;

  @override
  ConsumerState<TagMediaScreen> createState() => _TagMediaScreenState();
}

class _TagMediaScreenState extends ConsumerState<TagMediaScreen> {
  static const _pageSize = 30;
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final List<Scene> _scenes = [];
  final List<StashImage> _images = [];
  _MediaKind _kind = _MediaKind.scenes;
  int _sceneTotal = 0;
  int _imageTotal = 0;
  int _scenePage = 0;
  int _imagePage = 0;
  bool _loadingScenes = false;
  bool _loadingImages = false;
  String? _sceneError;
  String? _imageError;
  String _searchQuery = '';
  Timer? _searchTimer;
  String? _serverId;

  @override
  void initState() {
    super.initState();
    _serverId = ref.read(activeServerSessionProvider)?.id;
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadInitial());
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _scheduleSearch(String value) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 450), () {
      final next = value.trim();
      if (next == _searchQuery || !mounted) return;
      setState(() => _searchQuery = next);
      _loadInitial();
    });
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter >= 650) return;
    if (_kind == _MediaKind.scenes) {
      if (_sceneError == null) _loadScenes();
    } else {
      if (_imageError == null) _loadImages();
    }
  }

  Future<void> _loadInitial() async {
    await Future.wait([
      _loadScenes(reset: true),
      if (!widget.scenesOnly) _loadImages(reset: true),
    ]);
  }

  Future<void> _refresh() => _kind == _MediaKind.scenes
      ? _loadScenes(reset: true)
      : _loadImages(reset: true);

  Future<void> _loadScenes({bool reset = false, bool force = false}) async {
    if (_loadingScenes || (!reset && !force && _scenes.length >= _sceneTotal)) {
      return;
    }
    final api = ref.read(stashApiProvider);
    if (api == null) return;
    final serverId = _serverId;
    final requestQuery = _searchQuery;
    setState(() {
      _loadingScenes = true;
      _sceneError = null;
      if (reset) {
        _scenePage = 0;
        _sceneTotal = 0;
        _scenes.clear();
      }
    });
    try {
      final page = _scenePage + 1;
      final result = await api.findScenes(
        page: page,
        perPage: _pageSize,
        tagId: widget.tagId,
        query: requestQuery,
      );
      if (!mounted ||
          requestQuery != _searchQuery ||
          ref.read(activeServerSessionProvider)?.id != serverId) {
        return;
      }
      setState(() {
        _scenePage = page;
        _sceneTotal = result.total;
        _scenes.addAll(result.items);
      });
    } catch (error) {
      if (mounted) setState(() => _sceneError = friendlyError(error));
    } finally {
      if (mounted) {
        setState(() => _loadingScenes = false);
        if (requestQuery != _searchQuery) _loadScenes(reset: true);
      }
    }
  }

  Future<void> _loadImages({bool reset = false, bool force = false}) async {
    if (_loadingImages || (!reset && !force && _images.length >= _imageTotal)) {
      return;
    }
    final api = ref.read(stashApiProvider);
    if (api == null) return;
    final serverId = _serverId;
    final requestQuery = _searchQuery;
    setState(() {
      _loadingImages = true;
      _imageError = null;
      if (reset) {
        _imagePage = 0;
        _imageTotal = 0;
        _images.clear();
      }
    });
    try {
      final page = _imagePage + 1;
      final result = await api.findImages(
        page: page,
        perPage: _pageSize,
        tagId: widget.tagId,
        query: requestQuery,
      );
      if (!mounted ||
          requestQuery != _searchQuery ||
          ref.read(activeServerSessionProvider)?.id != serverId) {
        return;
      }
      setState(() {
        _imagePage = page;
        _imageTotal = result.total;
        _images.addAll(result.items);
      });
    } catch (error) {
      if (mounted) setState(() => _imageError = friendlyError(error));
    } finally {
      if (mounted) {
        setState(() => _loadingImages = false);
        if (requestQuery != _searchQuery) _loadImages(reset: true);
      }
    }
  }

  void _openImage(StashImage image) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TagImageViewer(
          tagId: widget.tagId,
          query: _searchQuery,
          initialItems: List.of(_images),
          total: _imageTotal,
          page: _imagePage,
          initialId: image.id,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final isScenes = _kind == _MediaKind.scenes;
    final loading = isScenes ? _loadingScenes : _loadingImages;
    final error = isScenes ? _sceneError : _imageError;
    final isEmpty = isScenes ? _scenes.isEmpty : _images.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.tagName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Column(
        children: [
          if (!widget.scenesOnly)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<_MediaKind>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: _MediaKind.scenes,
                      icon: const Icon(Icons.movie_outlined),
                      label: Text('视频 $_sceneTotal'),
                    ),
                    ButtonSegment(
                      value: _MediaKind.images,
                      icon: const Icon(Icons.image_outlined),
                      label: Text('图片 $_imageTotal'),
                    ),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (values) {
                    setState(() => _kind = values.first);
                    if (_kind == _MediaKind.images &&
                        _images.isEmpty &&
                        !_loadingImages) {
                      _loadImages(reset: true);
                    }
                  },
                  style: ButtonStyle(
                    side: const WidgetStatePropertyAll(BorderSide.none),
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? tokens.surface
                          : Colors.transparent,
                    ),
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? tokens.primary
                          : tokens.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, widget.scenesOnly ? 2 : 0, 16, 10),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchController,
              builder: (context, value, _) => TextField(
                controller: _searchController,
                onChanged: _scheduleSearch,
                onSubmitted: (value) {
                  _searchTimer?.cancel();
                  final next = value.trim();
                  if (next == _searchQuery) return;
                  setState(() => _searchQuery = next);
                  _loadInitial();
                },
                decoration: InputDecoration(
                  hintText: isScenes ? '搜索当前标签中的视频' : '搜索当前标签中的图片',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: value.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          onPressed: () {
                            _searchTimer?.cancel();
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                            _loadInitial();
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
          ),
          Expanded(
            child: error != null && isEmpty
                ? EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: '加载失败',
                    message: error,
                  )
                : loading && isEmpty
                ? const Center(child: CircularProgressIndicator())
                : isEmpty
                ? EmptyState(
                    icon: isScenes
                        ? Icons.video_library_outlined
                        : Icons.image_not_supported_outlined,
                    title: isScenes ? '这个分类没有视频' : '这个标签没有图片',
                    message: '返回后可以选择其他分类或标签。',
                  )
                : LayoutBuilder(
                    builder: (context, outerConstraints) {
                      final width = outerConstraints.maxWidth - 32;
                      final columns = sceneGridColumns(width);
                      final scaler = MediaQuery.textScalerOf(context);
                      final textHeight =
                          8 +
                          scaler.scale(13) * 1.5 +
                          2 +
                          scaler.scale(11) * 1.5 +
                          10;
                      final cellWidth =
                          (width - (columns - 1) * 11) / columns;
                      return RefreshIndicator(
                        onRefresh: _refresh,
                        child: CustomScrollView(
                          key: ValueKey(_kind),
                          controller: _scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                              sliver: isScenes
                                  ? SliverGrid.builder(
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: columns,
                                            crossAxisSpacing: 11,
                                            mainAxisSpacing: 18,
                                            mainAxisExtent: sceneCardExtent(
                                              BoxConstraints(maxWidth: width),
                                              context,
                                              horizontalPadding: 0,
                                            ),
                                          ),
                                      itemCount: _scenes.length,
                                      itemBuilder: (_, index) => SceneCard(
                                        scene: _scenes[index],
                                        index: index,
                                      ),
                                    )
                                  : SliverGrid.builder(
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: columns,
                                            crossAxisSpacing: 11,
                                            mainAxisSpacing: 18,
                                            mainAxisExtent:
                                                cellWidth * 10 / 16 +
                                                textHeight,
                                          ),
                                      itemCount: _images.length,
                                      itemBuilder: (_, index) => StashImageCard(
                                        image: _images[index],
                                        onTap: () =>
                                            _openImage(_images[index]),
                                      ),
                                    ),
                            ),
                            if (error != null && !isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    children: [
                                      Text('加载更多失败：$error'),
                                      TextButton(
                                        onPressed: () => isScenes
                                            ? _loadScenes(force: true)
                                            : _loadImages(force: true),
                                        child: const Text('重试加载下一页'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (loading)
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
                  ),
          ),
        ],
      ),
    );
  }
}

/// 标签图片查看器：支持左右滑动、缩放锁定与按页继续加载，拥有自己的分页状态。
class TagImageViewer extends ConsumerStatefulWidget {
  const TagImageViewer({
    super.key,
    required this.tagId,
    required this.query,
    required this.initialItems,
    required this.total,
    required this.page,
    required this.initialId,
  });

  final String tagId;
  final String query;
  final List<StashImage> initialItems;
  final int total;
  final int page;
  final String initialId;

  @override
  ConsumerState<TagImageViewer> createState() => _TagImageViewerState();
}

class _TagImageViewerState extends ConsumerState<TagImageViewer> {
  static const _pageSize = 30;
  PageController? _pages;
  late List<StashImage> _items;
  late int _total;
  late int _page;
  int _position = 0;
  bool _loadingMore = false;
  String? _error;
  String? _serverId;
  int _generation = 0;
  bool _pageZoomed = false;
  bool _pageMultiTouch = false;
  String? _visibleId;
  final Map<String, int> _resetTokens = <String, int>{};

  bool get _pageLocked => _pageZoomed || _pageMultiTouch;

  double _countHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(12) * 1.5 + 10;
  bool get _hasMore => _items.length < _total;

  int _resetTokenFor(String id) => _resetTokens[id] ?? 0;

  void _resetZoomFor(String? id) {
    if (id == null) return;
    _resetTokens[id] = _resetTokenFor(id) + 1;
  }

  void _setZoomState(String id, {bool? zoomed, bool? multiTouch}) {
    if (!mounted || id != _visibleId) return;
    final nextZoomed = zoomed ?? _pageZoomed;
    final nextMultiTouch = multiTouch ?? _pageMultiTouch;
    if (nextZoomed == _pageZoomed && nextMultiTouch == _pageMultiTouch) return;
    setState(() {
      _pageZoomed = nextZoomed;
      _pageMultiTouch = nextMultiTouch;
    });
  }

  @override
  void initState() {
    super.initState();
    _items = List.of(widget.initialItems);
    _total = widget.total;
    _page = widget.page;
    _visibleId = widget.initialId;
    final index = _items.indexWhere((item) => item.id == widget.initialId);
    _position = index >= 0 ? index : 0;
    _pages = PageController(initialPage: _position);
    _serverId = ref.read(activeServerSessionProvider)?.id;
  }

  @override
  void dispose() {
    _generation++;
    _pages?.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final api = ref.read(stashApiProvider);
    if (api == null) return;
    final generation = _generation;
    final serverId = _serverId;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final result = await api.findImages(
        page: _page + 1,
        perPage: _pageSize,
        tagId: widget.tagId,
        query: widget.query,
      );
      if (!mounted || generation != _generation) return;
      if (ref.read(activeServerSessionProvider)?.id != serverId) {
        // 切服后丢弃响应并复位加载状态，切回原服务器时仍可继续加载。
        setState(() => _loadingMore = false);
        return;
      }
      final seen = _items.map((item) => item.id).toSet();
      final wasAtTail = _position >= _items.length;
      setState(() {
        _items = [
          ..._items,
          ...result.items.where((item) => seen.add(item.id)),
        ];
        _total = result.total;
        _page += 1;
        _loadingMore = false;
        if (wasAtTail && _items.isNotEmpty) {
          // 尾部加载页被追加的图片替换后同步当前页与标题。
          _position = _items.length - 1;
          _visibleId = _items[_position].id;
          _pageZoomed = false;
          _pageMultiTouch = false;
        }
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingMore = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _move(int delta) async {
    if (_pages == null) return;
    final serverId = _serverId;
    if (_position >= _items.length) {
      // 当前停在尾部加载页，继续等待加载完成后前进。
      if (_hasMore) await _loadMore();
      if (!mounted || _pages == null) return;
      final target = delta > 0 ? _items.length - 1 : _items.length - 2;
      if (target < 0 || target >= _items.length) return;
      if (_pages!.hasClients) {
        await _pages!.animateToPage(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
      return;
    }
    final next = _position + delta;
    if (next >= _items.length && _hasMore) await _loadMore();
    if (!mounted ||
        _pages == null ||
        ref.read(activeServerSessionProvider)?.id != serverId) {
      return;
    }
    if (next < 0 || next >= _items.length) return;
    final fromId = _position >= 0 && _position < _items.length
        ? _items[_position].id
        : null;
    if (fromId != null) {
      setState(() {
        _resetZoomFor(fromId);
        _pageZoomed = false;
        _pageMultiTouch = false;
      });
    }
    if (!_pages!.hasClients) return;
    await _pages!.animateToPage(
      next,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: buildStashDarkTheme(),
      child: Builder(builder: _buildViewer),
    );
  }

  Widget _buildViewer(BuildContext context) {
    final tokens = StashTokens.of(context);
    if (ref.watch(activeServerSessionProvider)?.id != _serverId) {
      return Scaffold(
        appBar: AppBar(title: const Text('图片浏览已结束')),
        body: const Center(child: Text('服务器已切换，请返回后重新打开图片。')),
      );
    }
    if (_items.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('此范围已没有图片，请返回刷新。')),
      );
    }
    final atTail = _hasMore && _position >= _items.length;
    if (!atTail) _position = _position.clamp(0, _items.length - 1);
    final current = _items[atTail ? _items.length - 1 : _position];
    if (_visibleId != current.id) {
      final previous = _visibleId;
      _visibleId = current.id;
      _pageZoomed = false;
      _pageMultiTouch = false;
      if (previous != null) _resetZoomFor(previous);
    }
    final showTail = _hasMore || _error != null || _loadingMore;
    return Scaffold(
      backgroundColor: tokens.playerBackground,
      appBar: AppBar(
        title: Text(
          current.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(_countHeight(context)),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '${_position + 1} / $_total',
              style: TextStyle(
                color: tokens.onPlayer.withValues(alpha: 0.72),
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
      body: PageView.builder(
        controller: _pages,
        physics: _pageLocked ? const NeverScrollableScrollPhysics() : null,
        itemCount: _items.length + (showTail ? 1 : 0),
        onPageChanged: (index) {
          if (index >= _items.length) {
            // 停在尾部加载页时保留可见的最后一张并触发加载。
            setState(() => _position = index);
            _loadMore();
            return;
          }
          final fromId = _visibleId;
          final nextId = _items[index].id;
          setState(() {
            _position = index;
            _visibleId = nextId;
            _pageZoomed = false;
            _pageMultiTouch = false;
            if (fromId != null && fromId != nextId) _resetZoomFor(fromId);
          });
          if (index >= _items.length - 3 && _error == null) _loadMore();
        },
        itemBuilder: (_, index) {
          if (index >= _items.length) {
            return Center(
              child: _error != null
                  ? TextButton(
                      onPressed: _loadMore,
                      child: const Text('下一页加载失败，点击重试'),
                    )
                  : const CircularProgressIndicator(),
            );
          }
          final image = _items[index];
          final url = image.imageUrl.isEmpty
              ? image.thumbnailUrl
              : image.imageUrl;
          return ZoomableImageViewport(
            viewerKey: ValueKey(image.id),
            url: url,
            resetToken: _resetTokenFor(image.id),
            onZoomChanged: (zoomed) => _setZoomState(image.id, zoomed: zoomed),
            onMultiTouchChanged: (multiTouch) =>
                _setZoomState(image.id, multiTouch: multiTouch),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton.icon(
                onPressed: _position > 0 ? () => _move(-1) : null,
                icon: const Icon(Icons.chevron_left),
                label: const Text('上一张'),
              ),
              TextButton.icon(
                onPressed:
                    _position < _items.length - 1 ||
                        _hasMore ||
                        _position >= _items.length
                    ? () => _move(1)
                    : null,
                icon: const Icon(Icons.chevron_right),
                label: const Text('下一张'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
