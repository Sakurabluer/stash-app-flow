import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/server/server_session.dart';
import '../scanning/scan_provider.dart';
import '../scanning/scan_widgets.dart';
import 'directory_browser.dart';
import 'directory_index.dart';
import 'directory_providers.dart';

export 'directory_browser.dart'
    show DirectoryBrowser, showDirectoryPreferences;
export 'directory_browser_widgets.dart' show SameDirectoryEntry;
export 'directory_browser_controller.dart'
    show directoryContentsLocation, directoryLocation;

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
