import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../models/tag_media.dart';
import 'scene_widgets.dart';
import 'stash_network_image.dart';
import 'zoomable_image_viewport.dart';

class AuthenticatedImage extends ConsumerWidget {
  const AuthenticatedImage({
    super.key,
    required this.url,
    this.fit = BoxFit.contain,
    this.decodeScale = 1.0,
    this.decodeCap = 1600,
    this.backgroundColor,
  });
  final String url;
  final BoxFit fit;
  final double decodeScale;
  final int decodeCap;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = StashTokens.of(context);
    final background = backgroundColor ?? tokens.surfaceMuted;
    return StashNetworkImage(
      url: url,
      fit: fit,
      decodeScale: decodeScale,
      decodeCap: decodeCap,
      placeholder: ColoredBox(color: background),
      invalid: ColoredBox(
        color: background,
        child: Center(
          child: Icon(
            Icons.image_not_supported_outlined,
            color: tokens.textTertiary,
          ),
        ),
      ),
      errorBuilder: (context, retry) => ColoredBox(
        color: background,
        child: Center(
          child: TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('重试'),
          ),
        ),
      ),
    );
  }
}

class StashImageCard extends StatelessWidget {
  const StashImageCard({super.key, required this.image, this.onTap});
  final StashImage image;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return PressableScale(
      onTap:
          onTap ??
          () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SingleImageViewer(image: image),
            ),
          ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AuthenticatedImage(
                url: image.thumbnailUrl,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            image.title,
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
            image.width > 0 ? '${image.width} × ${image.height}' : '图片',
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
    );
  }
}

class SingleImageViewer extends StatelessWidget {
  const SingleImageViewer({super.key, required this.image});
  final StashImage image;
  @override
  Widget build(BuildContext context) => Theme(
    data: buildStashDarkTheme(),
    child: Builder(
      builder: (context) => Scaffold(
        backgroundColor: StashTokens.of(context).playerBackground,
        appBar: AppBar(
          title: Text(
            image.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: ZoomableImageViewport(
          url: image.imageUrl.isEmpty ? image.thumbnailUrl : image.imageUrl,
        ),
      ),
    ),
  );
}
