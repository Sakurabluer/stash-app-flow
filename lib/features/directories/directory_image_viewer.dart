import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/server/server_session.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/zoomable_image_viewport.dart';
import 'directory_images.dart';
import 'directory_index.dart';
import 'directory_providers.dart';
import 'directory_screen.dart';

class DirectoryImageViewer extends ConsumerStatefulWidget {
  const DirectoryImageViewer({
    super.key,
    required this.query,
    required this.initialId,
    this.standalone = false,
  });
  final DirectoryImageQuery query;
  final String initialId;
  final bool standalone;
  @override
  ConsumerState<DirectoryImageViewer> createState() =>
      _DirectoryImageViewerState();
}

class _DirectoryImageViewerState extends ConsumerState<DirectoryImageViewer> {
  PageController? _pages;
  String? _currentId;
  String? _serverId;
  int _position = 0;
  bool _restoring = false;
  bool _restoreFailed = false;
  bool _restorePaused = false;
  int _restoreSeq = 0;
  bool _syncPage = false;
  bool _syncScheduled = false;
  bool _jumping = false;
  bool _pageZoomed = false;
  bool _pageMultiTouch = false;
  String? _visibleId;
  final Map<String, int> _resetTokens = <String, int>{};

  bool get _pageLocked => _pageZoomed || _pageMultiTouch;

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
    _currentId = widget.initialId;
    _visibleId = widget.initialId;
    _serverId = ref.read(activeServerSessionProvider)?.id;
  }

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  Future<void> _move(int delta) async {
    if (_restoring) return;
    final current = ref
        .read(directoryImagesProvider(widget.query))
        .asData
        ?.value;
    if (current == null || _pages == null) return;
    var next = _position + delta;
    if (next >= current.items.length && current.hasMore) {
      await ref.read(directoryImagesProvider(widget.query).notifier).loadMore();
    }
    if (!mounted) return;
    final data = ref.read(directoryImagesProvider(widget.query)).asData?.value;
    if (data == null || next < 0 || next >= data.items.length) return;
    final fromId = _position >= 0 && _position < data.items.length
        ? data.items[_position].id
        : null;
    if (fromId != null) {
      setState(() {
        _resetZoomFor(fromId);
        _pageZoomed = false;
        _pageMultiTouch = false;
      });
    }
    await _pages!.animateToPage(
      next,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(activeServerSessionProvider)?.id != _serverId) {
      _restoring = false;
      _restoreFailed = false;
      _restorePaused = false;
      _restoreSeq++;
      _syncPage = false;
      _jumping = false;
      _position = 0;
      final oldPages = _pages;
      _pages = null;
      if (oldPages != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => oldPages.dispose());
      }
      return _DarkShell(
        child: Scaffold(
          appBar: AppBar(title: const Text('图片浏览已结束')),
          body: const Center(child: Text('服务器已切换，请返回后重新打开图片。')),
        ),
      );
    }
    final complete = ref.watch(directoryProvider.select((s) => s.complete));
    if (!complete) {
      return _DarkShell(
        child: Scaffold(
          appBar: AppBar(title: const Text('图片')),
          body: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('图片列表加载中…'),
              ],
            ),
          ),
        ),
      );
    }
    if (!widget.query.byDate) {
      ref.watch(
        directoryImageOrderProvider((
          path: widget.query.path,
          recursive: widget.query.recursive,
        )),
      );
    }
    final result = ref.watch(directoryImagesProvider(widget.query));
    final data = result.asData?.value;
    if (data == null) {
      return _DarkShell(
        child: Scaffold(
          appBar: AppBar(title: const Text('图片')),
          body: result.hasError
              ? Center(
                  child: TextButton(
                    onPressed: () => ref
                        .read(directoryImagesProvider(widget.query).notifier)
                        .retry(),
                    child: const Text('图片列表加载失败，点击重试'),
                  ),
                )
              : const Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (data.items.isEmpty) {
      return _DarkShell(
        child: Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('此范围已没有图片，请返回刷新。')),
        ),
      );
    }
    var targetIndex = data.items.indexWhere((item) => item.id == _currentId);
    final hasError = data.error != null;
    if (hasError) {
      // A temporary load failure must keep the target ID so a later retry can
      // still restore it; pause automatic restore until the error clears.
      _restorePaused = true;
    } else {
      _restorePaused = false;
      // Absent with more pages still unchecked is not removal; only an
      // error-free, fully loaded list confirms the target is gone.
      _restoreFailed = targetIndex < 0 && !data.hasMore;
    }
    if (targetIndex < 0 &&
        data.hasMore &&
        !_restoring &&
        !_restoreFailed &&
        !_restorePaused &&
        !hasError &&
        !data.loadingMore) {
      _restoring = true;
      final seq = ++_restoreSeq;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final serverId = _serverId;
        final api = ref.read(stashApiProvider);
        bool sameSession() =>
            mounted &&
            ref.read(activeServerSessionProvider)?.id == serverId &&
            identical(ref.read(stashApiProvider), api);
        void endRestore() {
          if (mounted && _restoring && seq == _restoreSeq) {
            setState(() => _restoring = false);
          }
        }

        if (!sameSession()) {
          endRestore();
          return;
        }
        final targetId = _currentId;
        final provider = directoryImagesProvider(widget.query);
        final notifier = ref.read(provider.notifier);
        bool sameProvider() =>
            sameSession() &&
            seq == _restoreSeq &&
            identical(ref.read(provider.notifier), notifier);
        for (var attempts = 0; attempts < 5; attempts++) {
          if (!sameProvider()) {
            endRestore();
            return;
          }
          final current = ref.read(provider).asData?.value;
          if (current == null ||
              !current.hasMore ||
              current.error != null ||
              current.loadingMore) {
            break;
          }
          final before = current.items.length;
          try {
            await notifier.loadMore();
          } catch (_) {
            if (sameProvider()) {
              break;
            }
            endRestore();
            return;
          }
          if (!sameProvider()) {
            endRestore();
            return;
          }
          final after = ref.read(provider).asData?.value;
          if (after == null ||
              after.error != null ||
              after.items.length == before) {
            break;
          }
          if (targetId != null &&
              after.items.any((item) => item.id == targetId)) {
            break;
          }
        }
        if (!sameProvider()) {
          endRestore();
          return;
        }
        final settled = ref.read(provider).asData?.value;
        // Only settle when the target is confirmed gone (all pages loaded
        // without error); a temporary failure pauses auto-restore, and a
        // still-paged list keeps the target for the next restore round.
        if (seq == _restoreSeq &&
            settled != null &&
            targetId != null &&
            !settled.items.any((item) => item.id == targetId)) {
          if (settled.error != null) {
            _restorePaused = true;
          } else if (!settled.hasMore) {
            _restoreFailed = true;
          }
        }
        endRestore();
      });
    }
    final restoringTarget = targetIndex < 0 && !_restoreFailed;
    if (targetIndex >= 0) {
      if (_position != targetIndex) {
        _position = targetIndex;
        _syncPage = true;
      }
    } else {
      final fallback = _position.clamp(0, data.items.length - 1);
      if (_position != fallback) {
        _position = fallback;
        // Keep the index in range without jumping on every appended page;
        // sync once when the target appears or removal is confirmed.
        _syncPage = true;
      }
      if (!restoringTarget) {
        // The current image was removed (or could not be restored): settle on
        // the visible fallback item so title, page counter and PageView agree.
        _currentId = data.items[_position].id;
      }
    }
    if (_pages == null) {
      _pages = PageController(initialPage: _position);
      _syncPage = false;
    } else if (_syncPage && !restoringTarget && !hasError && !_syncScheduled) {
      _syncScheduled = true;
      final controller = _pages!;
      final target = _position;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncScheduled = false;
        if (!mounted ||
            _pages != controller ||
            !controller.hasClients ||
            _position != target) {
          return;
        }
        if (controller.page?.round() != target) {
          // jumpToPage reports the target synchronously (possibly via
          // intermediate pages); ignore callbacks only during the jump call.
          _jumping = true;
          try {
            controller.jumpToPage(target);
          } finally {
            _jumping = false;
          }
        }
        _syncPage = false;
      });
    }
    final current = data.items[_position.clamp(0, data.items.length - 1)];
    if (_visibleId != current.id) {
      final previous = _visibleId;
      _visibleId = current.id;
      _pageZoomed = false;
      _pageMultiTouch = false;
      if (previous != null) _resetZoomFor(previous);
    }
    final hidden = ref.watch(directoryProvider.select((s) => s.hidden));
    final source = current.filePaths
        .where(
          (p) => fileInScope(p, (
            path: widget.query.path,
            recursive: widget.query.recursive,
          ), hidden),
        )
        .firstOrNull;
    return _DarkShell(
      child: Scaffold(
        backgroundColor: StashTokens.dark.playerBackground,
        appBar: AppBar(
          title: Text(
            current.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          bottom: PreferredSize(
            preferredSize: Size.fromHeight(
              MediaQuery.textScalerOf(context).scale(12) * 1.5 + 10,
            ),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('${_position + 1} / ${data.total}'),
            ),
          ),
        ),
        body: PageView.builder(
          controller: _pages,
          physics: _pageLocked ? const NeverScrollableScrollPhysics() : null,
          itemCount: data.items.length + (data.hasMore ? 1 : 0),
          onPageChanged: (index) {
            if (_jumping) return;
            final fromId = _visibleId;
            final nextId = index < data.items.length
                ? data.items[index].id
                : null;
            setState(() {
              _position = index;
              _visibleId = nextId;
              _pageZoomed = false;
              _pageMultiTouch = false;
              if (fromId != null && fromId != nextId) _resetZoomFor(fromId);
              // Keep the target ID while a post-refresh restore is loading more
              // pages, or while a temporary failure is waiting to be retried.
              if (!_restoring &&
                  !restoringTarget &&
                  index < data.items.length) {
                _currentId = data.items[index].id;
              }
            });
            if (index >= data.items.length - 3 && data.error == null) {
              ref
                  .read(directoryImagesProvider(widget.query).notifier)
                  .loadMore();
            }
          },
          itemBuilder: (_, index) {
            if (index >= data.items.length) {
              return Center(
                child: data.error != null
                    ? TextButton(
                        onPressed: () => ref
                            .read(
                              directoryImagesProvider(widget.query).notifier,
                            )
                            .loadMore(),
                        child: const Text('下一页加载失败，点击重试'),
                      )
                    : const CircularProgressIndicator(),
              );
            }
            final image = data.items[index];
            final url = image.imageUrl.isEmpty
                ? image.thumbnailUrl
                : image.imageUrl;
            return ZoomableImageViewport(
              viewerKey: ValueKey(image.id),
              url: url,
              resetToken: _resetTokenFor(image.id),
              onZoomChanged: (zoomed) =>
                  _setZoomState(image.id, zoomed: zoomed),
              onMultiTouchChanged: (multiTouch) =>
                  _setZoomState(image.id, multiTouch: multiTouch),
            );
          },
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (source != null)
                  TextButton.icon(
                    onPressed: () {
                      final router = GoRouter.of(context);
                      Navigator.pop(context);
                      router.push(
                        directoryLocation(
                          parentPath(source),
                          standalone: widget.standalone,
                        ),
                      );
                    },
                    icon: const Icon(Icons.folder_open, size: 18),
                    label: Text(
                      parentPath(source),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    TextButton.icon(
                      onPressed: !_restoring && _position > 0
                          ? () => _move(-1)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                      label: const Text('上一张'),
                    ),
                    TextButton.icon(
                      onPressed:
                          !_restoring &&
                              (_position < data.items.length - 1 ||
                                  data.hasMore)
                          ? () => _move(1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                      label: const Text('下一张'),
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

class _DarkShell extends StatelessWidget {
  const _DarkShell({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      Theme(data: buildStashDarkTheme(), child: child);
}
