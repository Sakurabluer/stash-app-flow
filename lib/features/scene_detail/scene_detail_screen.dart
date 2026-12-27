import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../shared/models/scene.dart';
import '../../shared/providers.dart';
import '../../shared/widgets/scene_widgets.dart';
import '../directories/directory_screen.dart';
import '../../core/errors.dart';

class SceneDetailScreen extends ConsumerWidget {
  const SceneDetailScreen({
    super.key,
    required this.sceneId,
    this.initialScene,
  });

  final String sceneId;
  final Scene? initialScene;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (initialScene != null) return _SceneDetail(scene: initialScene!);
    return ref
        .watch(sceneProvider(sceneId))
        .when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (error, _) => Scaffold(
            appBar: AppBar(),
            body: EmptyState(
              icon: Icons.error_outline_rounded,
              title: '场景加载失败',
              message: friendlyError(error),
            ),
          ),
          data: (scene) => scene == null
              ? const Scaffold(
                  body: EmptyState(
                    icon: Icons.hide_source_rounded,
                    title: '场景不存在',
                    message: '该场景可能已从服务器删除。',
                  ),
                )
              : _SceneDetail(scene: scene),
        );
  }
}

class _SceneDetail extends ConsumerWidget {
  const _SceneDetail({required this.scene});

  final Scene scene;

  Future<void> _toggleFavorite(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(favoritesProvider.notifier);
    await notifier.toggle(scene.id);
    if (notifier.saveFailed && context.mounted && notifier.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('收藏保存失败，已恢复：${notifier.lastError}')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = StashTokens.of(context);
    final favorites =
        ref.watch(favoritesProvider).asData?.value ?? const <String>{};
    final isFavorite = favorites.contains(scene.id);
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 326,
            backgroundColor: tokens.playerBackground,
            surfaceTintColor: Colors.transparent,
            foregroundColor: tokens.onPlayer,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  SceneImage(scene: scene),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          const Color(0x400E1816),
                          Colors.transparent,
                          tokens.background,
                        ],
                        stops: const [0, 0.55, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 36),
            sliver: SliverList.list(
              children: [
                Text(
                  scene.title,
                  style: TextStyle(
                    color: tokens.text,
                    fontSize: 23,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${scene.date ?? '日期未知'} · ${scene.durationLabel} · ${scene.qualityLabel}',
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 12.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: scene.streamUrl.isEmpty
                            ? null
                            : () => context.push(
                                '/player/${scene.id}',
                                extra: scene,
                              ),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                        ),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('播放'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton(
                      tooltip: isFavorite ? '取消收藏' : '收藏',
                      onPressed: () => _toggleFavorite(context, ref),
                      icon: Icon(
                        isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(50),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        backgroundColor: isFavorite
                            ? const Color(0xFFFBECEB)
                            : tokens.surface,
                        foregroundColor: isFavorite
                            ? tokens.danger
                            : tokens.textSecondary,
                        side: BorderSide(
                          color: isFavorite
                              ? const Color(0xFFF1D0CE)
                              : tokens.outline,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SameDirectoryEntry(scene: scene),
                if (scene.tags.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in scene.tags)
                        ActionChip(
                          label: Text(tag.name),
                          tooltip: '查看“${tag.name}”标签内容',
                          onPressed: () => context.push(
                            Uri(
                              path: '/tags/${tag.id}',
                              queryParameters: {'name': tag.name},
                            ).toString(),
                          ),
                          backgroundColor: tokens.surfaceMuted,
                          labelStyle: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                          side: BorderSide.none,
                        ),
                    ],
                  ),
                ],
                if (scene.details.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    scene.details,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 13,
                      height: 1.65,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: tokens.outlineSoft),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Column(
                      children: [
                        _InfoRow(
                          label: '分辨率',
                          value: '${scene.width} × ${scene.height}',
                        ),
                        _InfoRow(label: '文件大小', value: scene.sizeLabel),
                        _InfoRow(label: '播放次数', value: '${scene.playCount}'),
                        if (scene.rating100 != null)
                          _InfoRow(
                            label: '评分',
                            value: (scene.rating100! / 20).toStringAsFixed(1),
                          ),
                        if (scene.filePath.isNotEmpty)
                          _InfoRow(
                            label: '文件路径',
                            value: scene.files.isEmpty
                                ? scene.filePath
                                : scene.files
                                      .map((file) => file.path)
                                      .where((p) => p.isNotEmpty)
                                      .join('\n'),
                            secondary: true,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.secondary = false,
  });

  final String label;
  final String value;
  final bool secondary;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.outlineSoft)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: tokens.textTertiary, fontSize: 13),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: secondary ? tokens.textSecondary : tokens.text,
                fontSize: secondary ? 11.5 : 13,
                fontWeight: secondary ? FontWeight.w500 : FontWeight.w600,
                fontFeatures: secondary
                    ? null
                    : const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
