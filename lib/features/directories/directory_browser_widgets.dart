import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../shared/models/scene.dart';
import 'directory_images.dart';
import 'directory_browser_controller.dart';
import 'directory_index.dart';
import 'directory_providers.dart';

class DirectorySectionTitle extends StatelessWidget {
  const DirectorySectionTitle(this.title, {super.key, this.subtitle});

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

class DirectoryScopeButton extends StatelessWidget {
  const DirectoryScopeButton({
    super.key,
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

class DirectoryFolderRow extends ConsumerWidget {
  const DirectoryFolderRow({
    super.key,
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

class DirectoryScopeHeaderDelegate extends SliverPersistentHeaderDelegate {
  DirectoryScopeHeaderDelegate({required this.height, required this.child});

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
  bool shouldRebuild(covariant DirectoryScopeHeaderDelegate oldDelegate) =>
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
