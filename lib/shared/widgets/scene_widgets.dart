import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../models/scene.dart';
import '../providers.dart';
import 'stash_network_image.dart';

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

  static const _lightFallbackColors = [
    Color(0xFFDCE5E1),
    Color(0xFFD4E4DE),
    Color(0xFFE2E9E4),
    Color(0xFFD9E2DF),
  ];

  static const _darkFallbackColors = [
    Color(0xFF1C2C29),
    Color(0xFF223430),
    Color(0xFF1E3B35),
    Color(0xFF2C403B),
  ];

  Widget _fallback(BuildContext context) {
    final tokens = StashTokens.of(context);
    final colors = Theme.of(context).brightness == Brightness.dark
        ? _darkFallbackColors
        : _lightFallbackColors;
    return ColoredBox(
      color: colors[fallbackIndex % colors.length],
      child: Center(
        child: Icon(Icons.movie_outlined, size: 34, color: tokens.textTertiary),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = StashTokens.of(context);
    return StashNetworkImage(
      url: scene.screenshotUrl,
      fit: fit,
      placeholder: ColoredBox(color: tokens.surfaceMuted),
      invalid: _fallback(context),
      errorBuilder: (context, retry) => _fallback(context),
    );
  }
}

/// Subtle press feedback shared by scene and image cards.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.onTap,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _pressed ? 0.975 : 1,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: InkWell(
        borderRadius: widget.borderRadius,
        onTap: widget.onTap,
        onHighlightChanged: _setPressed,
        child: widget.child,
      ),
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
    final tokens = StashTokens.of(context);
    return SizedBox(
      width: width,
      child: PressableScale(
        onTap: () => context.push('/scenes/${scene.id}', extra: scene),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SceneImage(scene: scene, fallbackIndex: index),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: _FavoriteButton(sceneId: scene.id),
                    ),
                    if (showProgress && scene.progress > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: scene.progress,
                          minHeight: 4,
                          color: tokens.progress,
                          backgroundColor: Colors.white38,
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
              style: TextStyle(
                color: tokens.text,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${scene.durationLabel} · ${scene.sizeLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tokens.textTertiary,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FavoriteButton extends ConsumerStatefulWidget {
  const _FavoriteButton({required this.sceneId});

  final String sceneId;

  @override
  ConsumerState<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends ConsumerState<_FavoriteButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1, end: 1.22), weight: 45),
    TweenSequenceItem(tween: Tween(begin: 1.22, end: 1.0), weight: 55),
  ]).animate(CurvedAnimation(parent: _bounce, curve: Curves.easeOut));
  bool? _wasFavorite;
  bool _tapped = false;

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final favorite = ref.watch(
      favoritesProvider.select(
        (value) => value.asData?.value.contains(widget.sceneId) ?? false,
      ),
    );
    if (_wasFavorite != null && _wasFavorite != favorite && _tapped) {
      // 只在用户点击触发收藏状态变化时播放一次有限弹跳，异步加载完成不弹。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _bounce.forward(from: 0);
      });
    }
    _tapped = false;
    _wasFavorite = favorite;
    return ScaleTransition(
      scale: _scale,
      child: IconButton(
        tooltip: favorite ? '取消收藏' : '收藏',
        onPressed: () async {
          _tapped = true;
          final notifier = ref.read(favoritesProvider.notifier);
          await notifier.toggle(widget.sceneId);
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
          color: favorite ? const Color(0xFFFF9A94) : tokens.onPlayer,
          size: 18,
        ),
        style: IconButton.styleFrom(
          backgroundColor: const Color(0x6B0E1816),
          minimumSize: const Size.square(34),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

/// Computes a card height that fits cover, title, metadata and the favorite
/// button under the current width, column count and text scale.
double sceneCardHeightForWidth(double cardWidth, BuildContext context) {
  final cover = cardWidth / (16 / 10);
  final scaler = MediaQuery.textScalerOf(context);
  final titleHeight = scaler.scale(13) * 1.5;
  final metaHeight = scaler.scale(11) * 1.5;
  // Add a buffer for font metric rounding so the card never overflows.
  return cover + 8 + titleHeight + 2 + metaHeight + 10;
}

double sceneCardExtent(
  BoxConstraints constraints,
  BuildContext context, {
  double horizontalPadding = 28,
}) {
  final width = constraints.maxWidth - horizontalPadding;
  final columns = sceneGridColumns(constraints.maxWidth);
  const spacing = 11.0;
  final cardWidth = (width - spacing * (columns - 1)) / columns;
  return sceneCardHeightForWidth(cardWidth, context);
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
          padding: padding ?? const EdgeInsets.fromLTRB(16, 8, 16, 28),
          shrinkWrap: shrinkWrap,
          physics: physics,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 11,
            mainAxisSpacing: 18,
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
  const SceneSliverGrid({
    super.key,
    required this.scenes,
    this.crossAxisExtent,
  });

  final List<Scene> scenes;

  /// Width available to the grid after outer horizontal padding. Passing it
  /// avoids a sliver layout builder that would rebuild on every scroll frame.
  final double? crossAxisExtent;

  @override
  Widget build(BuildContext context) {
    final width = math.max(
      0.0,
      crossAxisExtent ?? (MediaQuery.sizeOf(context).width - 32),
    );
    return SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: sceneGridColumns(width),
        crossAxisSpacing: 11,
        mainAxisSpacing: 18,
        mainAxisExtent: sceneCardExtent(
          BoxConstraints(maxWidth: width),
          context,
          horizontalPadding: 0,
        ),
      ),
      itemCount: scenes.length,
      itemBuilder: (_, index) => SceneCard(scene: scenes[index], index: index),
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
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 0,
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Icon(icon, size: 34, color: tokens.primary),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.textSecondary, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
