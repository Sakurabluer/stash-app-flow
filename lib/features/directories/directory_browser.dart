import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/server/server_session.dart';
import '../../shared/models/scene.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/image_widgets.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../player/playback_queue.dart';
import '../scanning/scan_widgets.dart';
import 'directory_browser_controller.dart';
import 'directory_browser_widgets.dart';
import 'directory_image_viewer.dart';
import 'directory_images.dart';
import 'directory_index.dart';
import 'directory_providers.dart';

Future<void> showDirectoryPreferences(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final state = ref.watch(directoryProvider);
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .75,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
                children: [
                  const ListTile(
                    title: Text(
                      '目录展示设置',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text('常用和隐藏设置仅保存在本 App'),
                  ),
                  const ListTile(
                    title: Text(
                      '常用目录',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (state.pinned.isEmpty)
                    const ListTile(subtitle: Text('可通过目录菜单添加常用目录')),
                  for (final path in state.pinned)
                    ListTile(
                      title: Text(state.index?.directory(path)?.path ?? path),
                      trailing: IconButton(
                        tooltip: '取消常用',
                        icon: const Icon(Icons.star_rounded),
                        onPressed: () => ref
                            .read(directoryProvider.notifier)
                            .togglePinned(path),
                      ),
                    ),
                  const ListTile(
                    title: Text(
                      '已隐藏目录',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (state.hidden.isEmpty)
                    const ListTile(subtitle: Text('没有隐藏目录')),
                  for (final path in state.hidden)
                    ListTile(
                      title: Text(state.index?.directory(path)?.path ?? path),
                      trailing: TextButton(
                        onPressed: () => ref
                            .read(directoryProvider.notifier)
                            .toggleHidden(path),
                        child: const Text('恢复显示'),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );

class DirectoryBrowser extends ConsumerStatefulWidget {
  const DirectoryBrowser({
    super.key,
    this.path,
    this.sceneId,
    this.recursive = false,
    this.initialImages = false,
    this.standalone = false,
  });

  final String? path;
  final String? sceneId;
  final bool recursive;
  final bool initialImages;
  final bool standalone;

  @override
  ConsumerState<DirectoryBrowser> createState() => _DirectoryBrowserState();
}

class _DirectoryBrowserState extends ConsumerState<DirectoryBrowser> {
  final _scroll = ScrollController();
  late final DirectoryBrowserController _browser;

  DirectoryImageQuery get _imageQuery => _browser.imageQuery;
  DirectoryScope get _scope => _browser.scope;
  bool get _images => _browser.images;
  bool get _byDate => _browser.byDate;
  bool get _descending => _browser.descending;
  List<String> get _ids => _browser.ids;
  List<Scene> get _scenes => _browser.scenes;
  bool get _loading => _browser.loading;
  String? get _error => _browser.error;
  int get _start => _browser.start;
  int get _end => _browser.end;

  String _directoryLocation(String path, {String? sceneId}) =>
      _browser.directoryLocationFor(path, sceneId: sceneId);

  String _contentsLocation(String path, {bool images = false}) =>
      _browser.contentsLocationFor(path, images: images);

  @override
  void initState() {
    super.initState();
    _browser = DirectoryBrowserController(
      api: ref.read(stashApiProvider),
      path: widget.path,
      recursive: widget.recursive,
      sceneId: widget.sceneId,
      initialImages: widget.initialImages,
      standalone: widget.standalone,
    )..addListener(_onBrowserChanged);
    _scroll.addListener(() {
      if (!_scroll.hasClients || _scroll.position.extentAfter >= 650) return;
      if (_images && widget.path != null) {
        final data = ref
            .read(directoryImagesProvider(_imageQuery))
            .asData
            ?.value;
        if (data != null && data.error == null) {
          ref.read(directoryImagesProvider(_imageQuery).notifier).loadMore();
        }
      } else if (_browser.canLoadVideosOnScroll) {
        _browser.loadMoreVideos();
      }
    });
  }

  void _onBrowserChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _browser.removeListener(_onBrowserChanged);
    _browser.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadVideos({bool previous = false}) =>
      _browser.loadMoreVideos(previous: previous);

  void _changeKind(bool images) {
    _browser.changeKind(images, ref.read(directoryProvider));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _changeSort(String action) {
    _browser.changeSort(action, ref.read(directoryProvider));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  double _headerHeight(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final small = scaler.scale(11) * 1.3;
    final body = scaler.scale(12.5) * 1.3;
    final crumb = math.max(34.0, body + 18);
    final scope = math.max(46.0, small + 30);
    final scopeNote = small + 12;
    final recursiveNote = body + 18;
    final controls = math.max(44.0, body + 20);
    final middle = widget.recursive ? recursiveNote : scope + scopeNote + 8;
    return crumb + 4 + middle + controls + 18;
  }

  Widget _breadcrumbs(DirectoryIndex index) {
    final path = widget.path!;
    final tokens = StashTokens.of(context);
    final ancestors = <String>[path];
    var parent = parentPath(path);
    while (parent.isNotEmpty) {
      ancestors.insert(0, parent);
      parent = parentPath(parent);
    }
    final root = ancestors.indexWhere((p) => index.roots.contains(pathKey(p)));
    final visible = root >= 0 ? ancestors.sublist(root) : ancestors;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          TextButton(
            onPressed: () => context.go('/all'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text('全部', style: TextStyle(color: tokens.textTertiary)),
          ),
          for (final p in visible) ...[
            Icon(
              Icons.chevron_right_rounded,
              size: 15,
              color: tokens.textTertiary,
            ),
            TextButton(
              onPressed: pathKey(p) == pathKey(path) && !widget.recursive
                  ? null
                  : () => context.push(_directoryLocation(p)),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(pathName(p)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _scopeHeader(
    DirectoryState state,
    AsyncValue<int?>? imageCount,
    AsyncValue<int?>? allImageCount,
  ) {
    final tokens = StashTokens.of(context);
    final complete = state.complete;
    final allCount = !complete
        ? null
        : widget.recursive
        ? imageCount?.asData?.value
        : allImageCount?.asData?.value;
    final index = state.index!;
    final videos = complete
        ? '${index.sceneCount(widget.path!, recursive: widget.recursive, hidden: state.hidden)}'
        : '…';
    final allVideos = complete
        ? '${index.sceneCount(widget.path!, recursive: true, hidden: state.hidden)}'
        : '…';
    final imageLabel = imageCount == null
        ? '…'
        : imageCount.hasError
        ? '重试'
        : imageCount.asData?.value ?? '…';
    return ColoredBox(
      color: tokens.background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _breadcrumbs(index),
            const SizedBox(height: 4),
            if (!widget.recursive) ...[
              Row(
                children: [
                  Expanded(
                    child: DirectoryScopeButton(
                      icon: Icons.video_library_outlined,
                      label: '全部视频 $allVideos',
                      onTap: () =>
                          context.push(_contentsLocation(widget.path!)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DirectoryScopeButton(
                      icon: Icons.image_outlined,
                      label: '全部图片 ${allCount ?? '…'}',
                      onTap: () => context.push(
                        _contentsLocation(widget.path!, images: true),
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: Text(
                  '包含当前目录及所有子目录',
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  '范围：当前目录及所有子目录',
                  style: TextStyle(color: tokens.textTertiary, fontSize: 12),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: ChoiceChip(
                          label: FittedBox(child: Text('视频 $videos')),
                          selected: !_images,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onSelected: (_) => _changeKind(false),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: ChoiceChip(
                          label: FittedBox(child: Text('图片 $imageLabel')),
                          selected: _images,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onSelected: (_) {
                            if (imageCount?.hasError ?? false) {
                              ref.invalidate(
                                directoryImageCountProvider(_scope),
                              );
                            }
                            _changeKind(true);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                PopupMenuButton<String>(
                  tooltip: '排序',
                  onSelected: _changeSort,
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'name',
                      child: Text('文件名（自然排序）'),
                    ),
                    const PopupMenuItem(value: 'date', child: Text('添加时间')),
                    PopupMenuItem(
                      value: 'direction',
                      child: Text(_descending ? '切换为升序' : '切换为降序'),
                    ),
                  ],
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.outline),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.sort_rounded,
                            size: 15,
                            color: tokens.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          if (MediaQuery.sizeOf(context).width >= 380)
                            Text(
                              '${_byDate ? '添加时间' : '文件名'} ${_descending ? '↓' : '↑'}',
                              style: TextStyle(
                                color: tokens.textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String? _source(Iterable<String> files, DirectoryState state) =>
      _browser.source(files, state);

  Widget _sourceButton(String? file) {
    if (file == null) return const SizedBox(height: 30);
    final tokens = StashTokens.of(context);
    final parent = parentPath(file);
    final base = serverPath(widget.path!);
    final relative = pathWithin(parent, base)
        ? serverPath(
            parent,
          ).substring(base.length).replaceFirst(RegExp(r'^/'), '')
        : parent;
    return SizedBox(
      height: math.max(
        32.0,
        MediaQuery.textScalerOf(context).scale(11) * 1.5 + 10,
      ),
      child: TextButton.icon(
        onPressed: () => context.push(_directoryLocation(parent)),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 30),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(Icons.folder_open_rounded, size: 14, color: tokens.primary),
        label: Text(
          relative.isEmpty ? '当前目录' : relative,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: tokens.primary,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }

  PlaybackQueueSpec? _queueFor(Scene scene) {
    final serverId = ref.read(activeServerSessionProvider)?.id;
    if (serverId == null) return null;
    final index = _ids.indexOf(scene.id);
    return PlaybackQueueSpec(
      serverId: serverId,
      ids: _ids,
      initialIndex: index < 0 ? 0 : index,
      initialScene: scene,
      initialCache: {for (final item in _scenes) item.id: item},
    );
  }

  void _openPlayer(Scene scene) {
    final queue = _queueFor(scene);
    context.push(
      '/player/${scene.id}',
      extra: queue == null
          ? scene
          : PlayerRouteArgs(scene: scene, queue: queue),
    );
  }

  List<Widget> _videoSlivers(DirectoryState state, double gridWidth) {
    final tokens = StashTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final currentLabelHeight = scaler.scale(11) * 1.5 + 6;
    final actionHeight = math.max(32.0, scaler.scale(12.5) * 1.5 + 10);
    final columns = _columns(gridWidth);
    final cardWidth = gridWidth <= 0
        ? 0.0
        : (gridWidth - (columns - 1) * 11) / columns;
    final cardExtent = sceneCardHeightForWidth(cardWidth, context);
    final gridExtent =
        cardExtent +
        actionHeight +
        (widget.recursive ? actionHeight : 0) +
        currentLabelHeight +
        8;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_ids.length} 部视频（${widget.recursive ? '含子目录' : '本层'}）',
                      style: TextStyle(
                        color: tokens.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _start > 0
                          ? '已定位当前视频，可加载前面的影片'
                          : '已加载 ${_scenes.length} 部',
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 11.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (_start > 0)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _loading ? null : () => _loadVideos(previous: true),
                child: const Text('加载前 30 部'),
              ),
            ),
          ),
        ),
      if (_ids.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              '当前范围没有视频。可选择图片，或查看全部子目录内容。',
              style: TextStyle(color: tokens.textSecondary, fontSize: 13),
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: gridExtent,
            crossAxisSpacing: 11,
            mainAxisSpacing: 16,
          ),
          itemCount: _scenes.length,
          itemBuilder: (_, i) {
            final scene = _scenes[i];
            final file = _source(scene.files.map((f) => f.path), state);
            final current = scene.id == widget.sceneId;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (current)
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 2),
                    child: Text(
                      '当前视频',
                      style: TextStyle(
                        color: tokens.primary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                else
                  SizedBox(height: currentLabelHeight),
                SizedBox(
                  height: cardExtent,
                  child: SceneCard(
                    scene: scene,
                    index: i,
                    displayTitle: file == null
                        ? null
                        : pathName(file).replaceFirst(RegExp(r'\.[^.]+$'), ''),
                  ),
                ),
                if (widget.recursive) _sourceButton(file),
                SizedBox(
                  height: actionHeight,
                  child: TextButton.icon(
                    onPressed: scene.streamUrl.isEmpty
                        ? null
                        : () => _openPlayer(scene),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('播放'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      if (_error != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Text('视频加载失败：$_error'),
                TextButton(
                  onPressed: () =>
                      _loadVideos(previous: _browser.retryPrevious),
                  child: const Text('重试加载'),
                ),
              ],
            ),
          ),
        ),
      if (_loading)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      if (!_loading && _error == null && _end < _ids.length)
        SliverToBoxAdapter(
          child: Center(
            child: TextButton(
              onPressed: _loadVideos,
              child: const Text('加载更多视频'),
            ),
          ),
        ),
    ];
  }

  List<Widget> _imageSlivers(
    DirectoryState state,
    double gridWidth,
    AsyncValue<DirectoryImagesState> result,
  ) {
    final tokens = StashTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final query = _imageQuery;
    final hiddenKey = jsonEncode(state.hidden.toList()..sort());
    final retained = result.hasValue ? result.value : null;
    final sameHidden =
        retained == null ||
        retained.hiddenKey == null ||
        retained.hiddenKey == hiddenKey;
    final textHeight =
        8 + scaler.scale(13) * 1.25 + 2 + scaler.scale(11) * 1.25 + 8;
    final columns = _columns(gridWidth);
    final cardWidth = gridWidth <= 0
        ? 0.0
        : (gridWidth - (columns - 1) * 11) / columns;
    final sourceHeight = math.max(32.0, scaler.scale(11) * 1.5 + 10);
    final imageExtent =
        cardWidth * 1.05 + textHeight + (widget.recursive ? sourceHeight : 0);
    List<Widget> dataSlivers(DirectoryImagesState data) => [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${data.total} 张图片（${widget.recursive ? '含子目录' : '本层'}）',
                style: TextStyle(
                  color: tokens.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '已加载 ${data.items.length} 张',
                style: TextStyle(
                  color: tokens.textTertiary,
                  fontSize: 11.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
      if (data.items.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              '当前范围没有已收录图片。可以查看全部子目录图片，或扫描新文件。',
              style: TextStyle(color: tokens.textSecondary, fontSize: 13),
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: imageExtent,
            crossAxisSpacing: 11,
            mainAxisSpacing: 16,
          ),
          itemCount: data.items.length,
          itemBuilder: (_, i) {
            final image = data.items[i];
            return Column(
              children: [
                Expanded(
                  child: StashImageCard(
                    image: image,
                    onTap: () =>
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DirectoryImageViewer(
                              query: query,
                              initialId: image.id,
                              standalone: widget.standalone,
                            ),
                          ),
                        ),
                  ),
                ),
                if (widget.recursive)
                  _sourceButton(_source(image.filePaths, state)),
              ],
            );
          },
        ),
      ),
      if (data.error != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Text(data.error!),
                TextButton(
                  onPressed: () => ref
                      .read(directoryImagesProvider(query).notifier)
                      .loadMore(),
                  child: const Text('重试加载'),
                ),
              ],
            ),
          ),
        ),
      if (data.loadingMore)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      if (data.hasMore && !data.loadingMore && data.error == null)
        SliverToBoxAdapter(
          child: Center(
            child: TextButton(
              onPressed: () =>
                  ref.read(directoryImagesProvider(query).notifier).loadMore(),
              child: const Text('加载更多图片'),
            ),
          ),
        ),
    ];
    return result.when(
      skipLoadingOnReload: sameHidden,
      loading: () => [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text(_byDate ? '正在加载图片…' : '正在准备当前范围的文件名排序…'),
              ],
            ),
          ),
        ),
      ],
      error: (error, _) => [
        if (result.hasValue && sameHidden) ...dataSlivers(result.requireValue),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Text('图片加载失败：$error'),
                TextButton(
                  onPressed: () =>
                      ref.read(directoryImagesProvider(query).notifier).retry(),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      ],
      data: dataSlivers,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final state = ref.watch(directoryProvider);
    final index = state.index;
    _browser.sync(state);
    // Hold the sorted index while this page owns the image list so changing
    // direction does not dispose and refetch the autoDispose index.
    if (widget.path != null && _images && !_byDate) {
      ref.watch(directoryImageOrderProvider(_scope));
    }
    final node = widget.path == null ? null : index?.directory(widget.path!);
    final children =
        node?.children
            .map((key) => index!.nodes[key]!)
            .where((n) => !state.isHidden(n.path))
            .toList() ??
        <MediaDirectory>[];
    children.sort((a, b) => naturalCompare(pathName(a.path), pathName(b.path)));
    final roots =
        index?.roots
            .map((key) => index.nodes[key]!)
            .where((n) => !state.isHidden(n.path))
            .toList() ??
        <MediaDirectory>[];
    final pinned =
        state.pinned
            .map((path) => index?.directory(path))
            .whereType<MediaDirectory>()
            .where((n) => !state.isHidden(n.path))
            .toList()
          ..sort((a, b) => naturalCompare(a.path, b.path));
    final showHeader = widget.path != null && index != null && node != null;
    final imageCount = showHeader && state.complete
        ? ref.watch(directoryImageCountProvider(_scope))
        : null;
    final allImageCount = showHeader && state.complete && !widget.recursive
        ? ref.watch(
            directoryImageCountProvider((path: widget.path!, recursive: true)),
          )
        : null;
    final imageResult =
        widget.path != null &&
            node != null &&
            state.complete &&
            _images
        ? ref.watch(directoryImagesProvider(_imageQuery))
        : null;
    return RefreshIndicator(
      onRefresh: () => ref.read(directoryProvider.notifier).refresh(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gridWidth = math.max(0.0, constraints.maxWidth - 28);
          return CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (widget.path != null && index != null && node != null)
                SliverPersistentHeader(
                  pinned: true,
                  delegate: DirectoryScopeHeaderDelegate(
                    height: _headerHeight(context),
                    child: _scopeHeader(state, imageCount, allImageCount),
                  ),
                ),
              const SliverToBoxAdapter(child: ScanStatusCard()),
              if (widget.path == null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '按目录浏览视频和图片',
                            style: TextStyle(
                              color: tokens.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => context.push('/tags'),
                          icon: const Icon(Icons.sell_outlined, size: 18),
                          label: const Text('标签'),
                        ),
                      ],
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (index != null && state.complete)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, bottom: 2),
                          child: Text(
                            '目录更新：${_time(index.updatedAt)}',
                            style: TextStyle(
                              fontSize: 11,
                              color: tokens.textTertiary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      if (state.error != null)
                        TextButton(
                          onPressed: state.loading
                              ? null
                              : () => ref
                                    .read(directoryProvider.notifier)
                                    .refresh(),
                          child: Text('${state.error} · 重试刷新'),
                        ),
                    ],
                  ),
                ),
              ),
              if (index == null)
                _neutralPlaceholder(state.loading ? '目录加载中…' : '暂无可显示内容'),
              if (widget.path == null && index != null) ...[
                if (pinned.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: DirectorySectionTitle('常用目录')),
                  _folderSliver(
                    pinned,
                    state,
                    fullPath: true,
                    standalone: widget.standalone,
                  ),
                ],
                const SliverToBoxAdapter(
                  child: DirectorySectionTitle('媒体根目录', subtitle: '数量包含子目录，图片按需加载'),
                ),
                _folderSliver(
                  roots,
                  state,
                  fullPath: true,
                  standalone: widget.standalone,
                ),
                if (roots.isEmpty)
                  if (!state.complete)
                    _neutralPlaceholder(state.loading ? '目录加载中…' : '暂无可显示内容')
                  else
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          '没有可显示的媒体目录。可在右上角菜单中恢复隐藏目录，或扫描媒体库。',
                          style: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
              ],
              if (widget.path != null && node != null) ...[
                if (!widget.recursive && children.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: DirectorySectionTitle('子目录')),
                  _folderSliver(children, state, standalone: widget.standalone),
                ],
                if (!state.complete)
                  _neutralPlaceholder(state.loading ? '内容加载中…' : '内容暂不可用')
                else if (_images && imageResult != null)
                  ..._imageSlivers(state, gridWidth, imageResult)
                else
                  ..._videoSlivers(state, gridWidth),
              ],
              if (widget.path != null && index != null && node == null)
                if (!state.complete)
                  _neutralPlaceholder(state.loading ? '目录加载中…' : '暂无可显示内容')
                else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '此目录暂无已收录内容，或已从服务器移除。可刷新目录后重试。',
                        style: TextStyle(color: tokens.textSecondary, fontSize: 13),
                      ),
                    ),
                  ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          );
        },
      ),
    );
  }

  Widget _neutralPlaceholder(String label) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: StashTokens.of(context).surfaceMuted,
                shape: BoxShape.circle,
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Icon(
                  Icons.folder_outlined,
                  size: 32,
                  color: StashTokens.of(context).textTertiary,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              style: TextStyle(
                color: StashTokens.of(context).textSecondary,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _folderSliver(
    List<MediaDirectory> folders,
    DirectoryState state, {
    bool fullPath = false,
    bool standalone = false,
  }) => SliverList.builder(
    itemCount: folders.length,
    itemBuilder: (_, i) {
      final batchStart = i ~/ 20 * 20;
      final paths = folders
          .skip(batchStart)
          .take(20)
          .map((folder) => folder.path)
          .toList();
      return DirectoryFolderRow(
        folder: folders[i],
        fullPath: fullPath,
        batch: jsonEncode(paths),
        standalone: standalone,
      );
    },
  );

  int _columns(double width) => width >= 900
      ? 4
      : width >= 600
      ? 3
      : 2;
  String _time(DateTime date) {
    final local = date.toLocal();
    return '${local.month}/${local.day} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}

