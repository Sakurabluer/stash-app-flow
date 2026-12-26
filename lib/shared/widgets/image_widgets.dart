import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../models/tag_media.dart';
import 'stash_network_image.dart';

class AuthenticatedImage extends ConsumerWidget {
  const AuthenticatedImage({
    super.key,
    required this.url,
    this.fit = BoxFit.contain,
    this.decodeScale = 1.0,
    this.decodeCap = 1600,
  });
  final String url;
  final BoxFit fit;
  final double decodeScale;
  final int decodeCap;

  static const _placeholder = ColoredBox(color: StashColors.surfaceHigh);

  static const _invalid = ColoredBox(
    color: StashColors.surfaceHigh,
    child: Center(child: Icon(Icons.image_not_supported_outlined)),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return StashNetworkImage(
      url: url,
      fit: fit,
      decodeScale: decodeScale,
      decodeCap: decodeCap,
      placeholder: _placeholder,
      invalid: _invalid,
      errorBuilder: (context, retry) => ColoredBox(
        color: StashColors.surfaceHigh,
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
  Widget build(BuildContext context) => InkWell(
    onTap:
        onTap ??
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SingleImageViewer(image: image),
          ),
        ),
    borderRadius: BorderRadius.circular(6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: AuthenticatedImage(
              url: image.thumbnailUrl,
              fit: BoxFit.cover,
            ),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          image.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        Text(
          image.width > 0 ? '${image.width} × ${image.height}' : '图片',
          style: const TextStyle(fontSize: 10, color: StashColors.muted),
        ),
      ],
    ),
  );
}

class SingleImageViewer extends StatelessWidget {
  const SingleImageViewer({super.key, required this.image});
  final StashImage image;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: Text(image.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    body: Center(
      child: InteractiveViewer(
        minScale: 1,
        maxScale: 5,
        child: AuthenticatedImage(
          url: image.imageUrl.isEmpty ? image.thumbnailUrl : image.imageUrl,
        ),
      ),
    ),
  );
}
