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
import '../scanning/scan_provider.dart';
import '../scanning/scan_widgets.dart';
import 'directory_image_viewer.dart';
import 'directory_images.dart';
import 'directory_index.dart';
import 'directory_providers.dart';

String directoryLocation(
  String path, {
  String? sceneId,
  bool standalone = false,
}) => Uri(
  path: standalone ? '/browse/directory' : '/all/directory',
  queryParameters: {'path': path, 'scene': ?sceneId},
).toString();

String directoryContentsLocation(
  String path, {
  bool images = false,
  bool standalone = false,
}) => Uri(
  path: standalone ? '/browse/contents' : '/all/contents',
  queryParameters: {'path': path, 'type': images ? 'images' : 'videos'},
).toString();

Future<void> showDirectoryPreferences(
  BuildContext context,
) => showModalBottomSheet<void>(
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
                    onPressed: () =>
                        ref.read(directoryProvider.notifier).togglePinned(path),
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
                    onPressed: () =>
                        ref.read(directoryProvider.notifier).toggleHidden(path),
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

class DirectoryScreen extends ConsumerWidget {
  const DirectoryScreen({
    super.key,
    this.path,
    this.sceneId,
    this.recursive = false,
    this.images = false,
    this.standalone = false,
  });
  final String? path;
  final String? sceneId;
  final bool recursive;
  final bool images;
  final bool standalone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(directoryProvider);
    final scan = ref.watch(scanProvider);
    final current = path;
    final canScan =
        current == null ||
        (validScanPath(current) &&
            state.index != null &&
            !state.index!.isArchivePath(current) &&
            state.index!.scanRoots.any((root) => pathWithin(current, root)));
    final hidden = current != null && state.hidden.contains(pathKey(current));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          current == null
              ? '全部'
              : '${pathName(current)}${recursive ? ' · 内容汇总' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (action) {
              if (action == 'scan') showScanDialog(context, ref, path: current);
              if (action == 'refresh') {
                ref.read(directoryProvider.notifier).refresh();
              }
              if (action == 'preferences') showDirectoryPreferences(context);
              if (current != null && action == 'pin') {
                ref.read(directoryProvider.notifier).togglePinned(current);
              }
              if (current != null && action == 'hide') {
                ref.read(directoryProvider.notifier).toggleHidden(current);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'scan',
                enabled: canScan && !scan.blocked,
                child: Text(current == null ? '扫描媒体库' : '扫描此目录'),
              ),
              PopupMenuItem(
                value: 'refresh',
                enabled: !state.loading,
                child: Text(current == null ? '刷新目录' : '刷新内容和目录'),
              ),
              if (current != null) ...[
                PopupMenuItem(
                  value: 'pin',
                  child: Text(
                    state.pinned.contains(pathKey(current))
                        ? '取消常用目录'
                        : '添加到常用目录',
                  ),
                ),
                PopupMenuItem(
                  value: 'hide',
                  child: Text(hidden ? '恢复显示此目录' : '隐藏此目录'),
                ),
              ],
              const PopupMenuItem(value: 'preferences', child: Text('目录展示设置')),
            ],
          ),
        ],
      ),
      body: DirectoryBrowser(
        key: ValueKey(
          '${ref.watch(activeServerSessionProvider)?.id}|$path|$recursive|$images|$sceneId',
        ),
        path: path,
        sceneId: sceneId,
        recursive: recursive,
        initialImages: images,
        standalone: standalone,
      ),
    );
  }
}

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
  late bool _images;
  bool _byDate = false;
  bool _descending = false;
  bool _kindInitialized = false;
  bool _sortInitialized = false;
  DirectoryIndex? _index;
  bool _indexComplete = false;
  String _hiddenKey = '';
  List<String> _ids = [];
  List<String> _loadedIds = [];
  List<Scene> _scenes = [];
  bool _loading = false;
  bool _retryPrevious = false;
  String? _error;
  int _start = 0;
  int _end = 0;
  int _request = 0;

  DirectoryImageQuery get _imageQuery => (
    path: widget.path!,
    recursive: widget.recursive,
    byDate: _byDate,
    descending: _descending,
  );
  DirectoryScope get _scope =>
      (path: widget.path!, recursive: widget.recursive);

  String _directoryLocation(String path, {String? sceneId}) =>
      directoryLocation(path, sceneId: sceneId, standalone: widget.standalone);

  String _contentsLocation(String path, {bool images = false}) =>
      directoryContentsLocation(
        path,
        images: images,
        standalone: widget.standalone,
      );

  @override
  void initState() {
    super.initState();
    _images = widget.initialImages;
    if (_images) {
      _byDate = true;
      _descending = true;
    }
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
      } else if (_error == null) {
        _loadVideos();
      }
    });
  }

  @override
  void dispose() {
    _request++;
    _scroll.dispose();
    super.dispose();
  }

  void _resetVideos(DirectoryState state, {bool focus = false}) {
    _request++;
    if (_images) {
      _ids = [];
      _start = 0;
      _end = 0;
      _loadedIds = [];
      _scenes = [];
      _loading = false;
      _error = null;
      return;
    }
    _ids = widget.path == null || state.index == null
        ? []
        : state.index!.sceneIds(
            widget.path!,
            recursive: widget.recursive,
            byDate: _byDate,
            descending: _descending,
            hidden: state.hidden,
          );
    final targetId = widget.sceneId;
    final position = targetId == null ? -1 : _ids.indexOf(targetId);
    if (!focus &&
        _scenes.isNotEmpty &&
        _windowMatches() &&
        (targetId == null || (position >= _start && position < _end))) {
      // Keep the already loaded window when the refreshed snapshot has the
      // same IDs around the located video, or for a plain directory refresh.
      _end = (_start + _scenes.length).clamp(0, _ids.length);
      _loading = false;
      _error = null;
      return;
    }
    _start = position >= 0 ? position : 0;
    _end = _start;
    _loadedIds = [];
    _scenes = [];
    _loading = false;
    _error = null;
    if (!_images) Future.microtask(_loadVideos);
  }

  bool _windowMatches() {
    if (_loadedIds.length != _scenes.map((s) => s.id).length) return false;
    for (var i = 0; i < _loadedIds.length; i++) {
      if (_loadedIds[i] != _scenes[i].id) return false;
    }
    if (_start + _loadedIds.length > _ids.length) return false;
    for (var i = 0; i < _loadedIds.length; i++) {
      if (_ids[_start + i] != _loadedIds[i]) return false;
    }
    return true;
  }

  Future<void> _loadVideos({bool previous = false}) async {
    if (!mounted ||
        _loading ||
        (previous ? _start == 0 : _end >= _ids.length)) {
      return;
    }
    final api = ref.read(stashApiProvider);
    if (api == null) return;
    final request = _request;
    final begin = previous ? (_start - 30).clamp(0, _start) : _end;
    final end = previous ? _start : (_end + 30).clamp(0, _ids.length);
    setState(() {
      _loading = true;
      _error = null;
      _retryPrevious = previous;
    });
    try {
      final items = await api.scenesByIds(_ids.sublist(begin, end));
      if (!mounted || request != _request) return;
      setState(() {
        if (previous) {
          _start = begin;
          _scenes = [...items, ..._scenes];
          _loadedIds = [..._ids.sublist(begin, end), ..._loadedIds];
        } else {
          _end = end;
          _scenes = [..._scenes, ...items];
          _loadedIds = [..._loadedIds, ..._ids.sublist(begin, end)];
        }
        _loading = false;
      });
    } catch (error) {
      if (mounted && request == _request) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  void _changeKind(bool images) {
    setState(() {
      _images = images;
      _kindInitialized = true;
      _sortInitialized = true;
      _byDate = images;
      _descending = images;
      _resetVideos(ref.read(directoryProvider));
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _changeSort(String action) {
    setState(() {
      if (action == 'direction') {
        _descending = !_descending;
      } else {
        _byDate = action == 'date';
        _descending = _byDate;
      }
      _sortInitialized = true;
      _resetVideos(ref.read(directoryProvider));
    });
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

  Widget _scopeHeader(DirectoryState state) {
    final tokens = StashTokens.of(context);
    final complete = state.complete;
    final imageCount = complete
        ? ref.watch(directoryImageCountProvider(_scope))
        : null;
    final allCount = !complete
        ? null
        : widget.recursive
        ? imageCount?.asData?.value
        : ref
              .watch(
                directoryImageCountProvider((
                  path: widget.path!,
                  recursive: true,
                )),
              )
              .asData
              ?.value;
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
                    child: _ScopeButton(
                      icon: Icons.video_library_outlined,
                      label: '全部视频 $allVideos',
                      onTap: () =>
                          context.push(_contentsLocation(widget.path!)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ScopeButton(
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

  String? _source(Iterable<String> files, DirectoryState state) {
    final matching =
        files.where((p) => fileInScope(p, _scope, state.hidden)).toList()
          ..sort(naturalCompare);
    return matching.firstOrNull;
  }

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

  List<Widget> _videoSlivers(DirectoryState state) {
    final tokens = StashTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final currentLabelHeight = scaler.scale(11) * 1.5 + 6;
    final actionHeight = math.max(32.0, scaler.scale(12.5) * 1.5 + 10);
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
        sliver: SliverLayoutBuilder(
          builder: (_, constraints) {
            final columns = _columns(constraints.crossAxisExtent);
            final width =
                (constraints.crossAxisExtent - (columns - 1) * 11) / columns;
            final cardExtent = sceneCardHeightForWidth(width, context);
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent:
                    cardExtent +
                    actionHeight +
                    (widget.recursive ? actionHeight : 0) +
                    currentLabelHeight +
                    8,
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
                            : pathName(
                                file,
                              ).replaceFirst(RegExp(r'\.[^.]+$'), ''),
                      ),
                    ),
                    if (widget.recursive) _sourceButton(file),
                    SizedBox(
                      height: actionHeight,
                      child: TextButton.icon(
                        onPressed: scene.streamUrl.isEmpty
                            ? null
                            : () => context.push(
                                '/player/${scene.id}',
                                extra: scene,
                              ),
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
                  onPressed: () => _loadVideos(previous: _retryPrevious),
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

  List<Widget> _imageSlivers(DirectoryState state) {
    final tokens = StashTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final query = _imageQuery;
    final result = ref.watch(directoryImagesProvider(query));
    final hiddenKey = jsonEncode(state.hidden.toList()..sort());
    final retained = result.hasValue ? result.value : null;
    final sameHidden =
        retained == null ||
        retained.hiddenKey == null ||
        retained.hiddenKey == hiddenKey;
    final textHeight =
        8 + scaler.scale(13) * 1.25 + 2 + scaler.scale(11) * 1.25 + 8;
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
        sliver: SliverLayoutBuilder(
          builder: (_, constraints) {
            final columns = _columns(constraints.crossAxisExtent);
            final width =
                (constraints.crossAxisExtent - (columns - 1) * 11) / columns;
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent:
                    width * 1.05 +
                    textHeight +
                    (widget.recursive
                        ? math.max(
                            32.0,
                            MediaQuery.textScalerOf(context).scale(11) * 1.5 +
                                10,
                          )
                        : 0),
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
    final hiddenKey = jsonEncode(state.hidden.toList()..sort());
    if (index != null &&
        (!identical(index, _index) ||
            hiddenKey != _hiddenKey ||
            state.complete != _indexComplete)) {
      final focus = _index == null;
      _index = index;
      _hiddenKey = hiddenKey;
      _indexComplete = state.complete;
      if (!_kindInitialized && widget.path != null && state.complete) {
        _images =
            widget.initialImages ||
            (!widget.recursive &&
                widget.sceneId == null &&
                index.sceneCount(
                      widget.path!,
                      recursive: true,
                      hidden: state.hidden,
                    ) ==
                    0);
        if (!_sortInitialized) {
          _byDate = _images;
          _descending = _images;
        }
        _kindInitialized = true;
      }
      _resetVideos(state, focus: focus);
    }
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
    return RefreshIndicator(
      onRefresh: () => ref.read(directoryProvider.notifier).refresh(),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (widget.path != null && index != null && node != null)
            SliverPersistentHeader(
              pinned: true,
              delegate: _ScopeHeaderDelegate(
                height: _headerHeight(context),
                child: _scopeHeader(state),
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
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  if (state.error != null)
                    TextButton(
                      onPressed: state.loading
                          ? null
                          : () =>
                                ref.read(directoryProvider.notifier).refresh(),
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
              const SliverToBoxAdapter(child: _SectionTitle('常用目录')),
              _folderSliver(
                pinned,
                state,
                fullPath: true,
                standalone: widget.standalone,
              ),
            ],
            const SliverToBoxAdapter(
              child: _SectionTitle('媒体根目录', subtitle: '数量包含子目录，图片按需加载'),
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
              const SliverToBoxAdapter(child: _SectionTitle('子目录')),
              _folderSliver(children, state, standalone: widget.standalone),
            ],
            if (!state.complete)
              _neutralPlaceholder(state.loading ? '内容加载中…' : '内容暂不可用')
            else if (_images)
              ..._imageSlivers(state)
            else
              ..._videoSlivers(state),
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
      return _FolderRow(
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: tokens.text,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: TextStyle(color: tokens.textTertiary, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _ScopeButton extends StatelessWidget {
  const _ScopeButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Icon(icon, size: 17, color: tokens.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.text,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderRow extends ConsumerWidget {
  const _FolderRow({
    required this.folder,
    required this.batch,
    this.fullPath = false,
    this.standalone = false,
  });
  final MediaDirectory folder;
  final String batch;
  final bool fullPath;
  final bool standalone;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = StashTokens.of(context);
    final state = ref.watch(directoryProvider);
    final complete = state.complete;
    final counts = complete
        ? ref.watch(folderImageCountsProvider(batch))
        : null;
    final images = complete ? counts?.asData?.value[folder.path] : null;
    final videos = complete
        ? state.index?.sceneCount(
            folder.path,
            recursive: true,
            hidden: state.hidden,
          )
        : null;
    final imageLabel = complete
        ? (images ?? (counts!.hasError ? '读取失败' : '…'))
        : '…';
    final hasError = counts?.hasError ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.outlineSoft),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(
            directoryLocation(folder.path, standalone: standalone),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Icon(
                      folder.archive
                          ? Icons.folder_zip_outlined
                          : Icons.folder_outlined,
                      size: 20,
                      color: tokens.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fullPath ? folder.path : pathName(folder.path),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.text,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '视频 ${videos ?? '…'} · 图片 $imageLabel（含子目录）',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '目录操作',
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: tokens.textTertiary,
                  ),
                  onSelected: (value) {
                    final controller = ref.read(directoryProvider.notifier);
                    if (value == 'pin') controller.togglePinned(folder.path);
                    if (value == 'hide') controller.toggleHidden(folder.path);
                    if (value == 'retry') {
                      ref.invalidate(folderImageCountsProvider(batch));
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'pin',
                      child: Text(
                        state.pinned.contains(pathKey(folder.path))
                            ? '取消常用目录'
                            : '添加到常用目录',
                      ),
                    ),
                    const PopupMenuItem(value: 'hide', child: Text('隐藏此目录')),
                    if (hasError)
                      const PopupMenuItem(
                        value: 'retry',
                        child: Text('重新读取图片数量'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScopeHeaderDelegate extends SliverPersistentHeaderDelegate {
  _ScopeHeaderDelegate({required this.height, required this.child});
  final double height;
  final Widget child;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => Material(
    color: StashTokens.of(context).background,
    elevation: overlapsContent ? 1 : 0,
    shadowColor: Colors.black26,
    child: child,
  );
  @override
  bool shouldRebuild(covariant _ScopeHeaderDelegate oldDelegate) =>
      oldDelegate.child != child || oldDelegate.height != height;
}

class SameDirectoryEntry extends ConsumerWidget {
  const SameDirectoryEntry({super.key, required this.scene});
  final Scene scene;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paths = <String, String>{};
    for (final file in [
      ...scene.files.map((f) => f.path),
      if (scene.files.isEmpty) scene.filePath,
    ]) {
      final path = parentPath(file);
      if (path.isNotEmpty) paths[pathKey(path)] = path;
    }
    if (paths.isEmpty) return const SizedBox.shrink();
    final tokens = StashTokens.of(context);
    final state = ref.watch(directoryProvider);
    String label(String path) {
      final index = state.index;
      final count = index != null && state.complete
          ? index.sceneCount(path, hidden: state.hidden)
          : null;
      return '${pathName(path)} · ${count == null ? '…' : '$count 部视频（本层）'}';
    }

    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tokens.outlineSoft),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          String? selected;
          if (paths.length == 1) {
            selected = paths.values.single;
          } else {
            selected = await showModalBottomSheet<String>(
              context: context,
              builder: (context) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
                  children: [
                    const ListTile(title: Text('选择视频所在目录')),
                    for (final path in paths.values)
                      ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(path),
                        subtitle: Text(label(path)),
                        onTap: () => Navigator.pop(context, path),
                      ),
                  ],
                ),
              ),
            );
          }
          if (selected != null && context.mounted) {
            // Push a root-level directory page so the scene detail stays in the
            // back stack. Switching to the All branch with go drops the detail,
            // while pushing the branch route from the root stack duplicates the
            // StatefulShellRoute match and its page key.
            context.push(
              directoryLocation(selected, sceneId: scene.id, standalone: true),
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.primaryContainer,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: SizedBox.square(
                  dimension: 36,
                  child: Icon(
                    Icons.folder_open_rounded,
                    size: 19,
                    color: tokens.primary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '同目录视频',
                      style: TextStyle(
                        color: tokens.text,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      paths.length == 1
                          ? label(paths.values.single)
                          : '${paths.length} 个关联目录 · 点击选择',
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 11.5,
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
  }
}
