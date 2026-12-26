import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/server/server_session.dart';
import '../models/scene.dart';
import '../models/scene_stream.dart';
import '../providers.dart';

class SceneImage extends ConsumerWidget {
  const SceneImage({
    super.key,
    required this.scene,
    this.fit = BoxFit.cover,
    this.fallbackIndex = 0,
  });

  final Scene scene;
  final BoxFit fit;
  final int fallbackIndex;

  static const _fallbackColors = [
    StashColors.surfaceHigh,
    Color(0xFF26322E),
    Color(0xFF292B31),
    Color(0xFF302B2B),
  ];

  Widget _fallback() => ColoredBox(
    color: _fallbackColors[fallbackIndex % _fallbackColors.length],
    child: const Center(
      child: Icon(Icons.movie_outlined, size: 34, color: StashColors.muted),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(activeServerSessionProvider);
    if (scene.screenshotUrl.isEmpty || session == null) return _fallback();
    final url = sanitizedMediaUrlString(
      scene.screenshotUrl,
      baseUrl: session.baseUrl,
    );
    if (url.isEmpty || !mediaUrlBelongsToServer(url, session.baseUrl)) {
      return _fallback();
    }
    return CachedNetworkImage(
      imageUrl: url,
      cacheKey: '${session.id}:$url',
      httpHeaders: {'ApiKey': session.apiKey},
      fit: fit,
      placeholder: (_, _) => const ColoredBox(
        color: StashColors.surfaceHigh,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      errorWidget: (_, _, _) => _fallback(),
    );
  }
}

class SceneCard extends StatelessWidget {
  const SceneCard({
    super.key,
    required this.scene,
    this.index = 0,
    this.width,
    this.showProgress = false,
    this.displayTitle,
  });

  final Scene scene;
  final int index;
  final double? width;
  final bool showProgress;
  final String? displayTitle;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: () => context.push('/scenes/${scene.id}', extra: scene),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SceneImage(scene: scene, fallbackIndex: index),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: _QualityBadge(label: scene.qualityLabel),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: _FavoriteButton(sceneId: scene.id),
                    ),
                    if (showProgress && scene.progress > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: scene.progress,
                          minHeight: 3,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              displayTitle ?? scene.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 3),
            Text(
              '${scene.durationLabel} · ${scene.qualityLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: StashColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _FavoriteButton extends ConsumerWidget {
  const _FavoriteButton({required this.sceneId});

  final String sceneId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorite = ref.watch(
      favoritesProvider.select(
        (value) => value.asData?.value.contains(sceneId) ?? false,
      ),
    );
    return IconButton(
      tooltip: favorite ? '取消收藏' : '收藏',
      onPressed: () async {
        final notifier = ref.read(favoritesProvider.notifier);
        await notifier.toggle(sceneId);
        if (notifier.saveFailed &&
            context.mounted &&
            notifier.lastError != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('收藏保存失败，已恢复：${notifier.lastError}')),
          );
        }
      },
      icon: Icon(
        favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        color: favorite ? StashColors.danger : Colors.white,
      ),
      style: IconButton.styleFrom(
        backgroundColor: const Color(0x88090B0A),
        minimumSize: const Size.square(34),
      ),
    );
  }
}

/// Computes a card height that fits cover, title, metadata and the favorite
/// button under the current width, column count and text scale.
double sceneCardExtent(
  BoxConstraints constraints,
  BuildContext context, {
  double horizontalPadding = 28,
}) {
  final width = constraints.maxWidth - horizontalPadding;
  final columns = sceneGridColumns(constraints.maxWidth);
  const spacing = 11.0;
  final cardWidth = (width - spacing * (columns - 1)) / columns;
  final cover = cardWidth / (16 / 10);
  final scaler = MediaQuery.textScalerOf(context);
  final titleHeight = scaler.scale(13) * 1.25;
  final metaHeight = scaler.scale(10) * 1.25;
  return cover + 8 + titleHeight + 3 + metaHeight + 6;
}

int sceneGridColumns(double width) => width >= 900
    ? 4
    : width >= 600
    ? 3
    : 2;

class SceneGrid extends StatelessWidget {
  const SceneGrid({
    super.key,
    required this.scenes,
    this.padding,
    this.shrinkWrap = false,
    this.physics,
  });

  final List<Scene> scenes;
  final EdgeInsetsGeometry? padding;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = sceneGridColumns(constraints.maxWidth);
        return GridView.builder(
          padding: padding ?? const EdgeInsets.fromLTRB(14, 8, 14, 28),
          shrinkWrap: shrinkWrap,
          physics: physics,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 11,
            mainAxisSpacing: 19,
            mainAxisExtent: sceneCardExtent(constraints, context),
          ),
          itemCount: scenes.length,
          itemBuilder: (_, index) =>
              SceneCard(scene: scenes[index], index: index),
        );
      },
    );
  }
}

/// Lazily built sliver grid of [SceneCard]s for use inside a [CustomScrollView].
/// The caller is responsible for outer padding via [SliverPadding].
class SceneSliverGrid extends StatelessWidget {
  const SceneSliverGrid({super.key, required this.scenes});

  final List<Scene> scenes;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: sceneGridColumns(width),
            crossAxisSpacing: 11,
            mainAxisSpacing: 19,
            mainAxisExtent: sceneCardExtent(
              BoxConstraints(maxWidth: width),
              context,
              horizontalPadding: 0,
            ),
          ),
          itemCount: scenes.length,
          itemBuilder: (_, index) =>
              SceneCard(scene: scenes[index], index: index),
        );
      },
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: StashColors.muted),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: StashColors.muted),
          ),
        ],
      ),
    ),
  );
}

class _QualityBadge extends StatelessWidget {
  const _QualityBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xCC090C0A),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        label,
        style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800),
      ),
    ),
  );
}
