import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/server/server_session.dart';
import '../models/scene_stream.dart';

typedef StashImageErrorBuilder =
    Widget Function(BuildContext context, Future<void> Function() retry);

/// Quantizes a decode width to 64px steps for the current layout and device
/// pixel ratio, capped so large screens never decode full-size originals.
int computeStashDecodeWidth(
  BuildContext context,
  double layoutWidth, {
  double scale = 1.0,
  int cap = 1600,
  int quantum = 64,
}) {
  final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
  final physical = layoutWidth * ratio * scale;
  if (!physical.isFinite || physical <= 0) return quantum;
  final quantized = (physical / quantum).ceil() * quantum;
  final limit = cap < quantum ? quantum : cap;
  return quantized.clamp(quantum, limit).toInt();
}

/// Builds the cached, authenticated provider for a media URL. The cache key is
/// scoped by server so switching servers never reuses another server's bytes.
ImageProvider<Object> buildStashImageProvider({
  required String imageUrl,
  required String cacheKey,
  required String apiKey,
  int? decodeWidth,
}) {
  final raw = CachedNetworkImageProvider(
    imageUrl,
    cacheKey: cacheKey,
    headers: {'ApiKey': apiKey},
  );
  return ResizeImage.resizeIfNeeded(decodeWidth, null, raw);
}

/// Clears both the disk cache and the in-memory keys for the raw provider and
/// its [ResizeImage] wrapper so a retry actually refetches the image.
Future<void> evictStashImage({
  required String imageUrl,
  required String cacheKey,
  required String apiKey,
  int? decodeWidth,
}) async {
  await CachedNetworkImage.evictFromCache(imageUrl, cacheKey: cacheKey);
  final raw = CachedNetworkImageProvider(
    imageUrl,
    cacheKey: cacheKey,
    headers: {'ApiKey': apiKey},
  );
  await raw.evict();
  await ResizeImage.resizeIfNeeded(decodeWidth, null, raw).evict();
}

/// Lightweight authenticated network image.
///
/// Uses [CachedNetworkImageProvider] directly under an [Image] widget instead
/// of [CachedNetworkImage]'s fade/placeholder wrapper, so grids avoid a fade
/// animation controller and an animated spinner per card. The URL is validated
/// against the configured server before any authenticated request is made.
class StashNetworkImage extends ConsumerStatefulWidget {
  const StashNetworkImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.decodeScale = 1.0,
    this.decodeCap = 1600,
    this.placeholder,
    this.invalid,
    this.errorBuilder,
  });

  final String url;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final double decodeScale;
  final int decodeCap;
  final Widget? placeholder;
  final Widget? invalid;
  final StashImageErrorBuilder? errorBuilder;

  @override
  ConsumerState<StashNetworkImage> createState() => _StashNetworkImageState();
}

class _StashNetworkImageState extends ConsumerState<StashNetworkImage> {
  int _attempt = 0;

  Widget _defaultInvalid(BuildContext context) {
    final tokens = StashTokens.of(context);
    return ColoredBox(
      color: tokens.surfaceMuted,
      child: Center(
        child: Icon(
          Icons.image_not_supported_outlined,
          color: tokens.textTertiary,
        ),
      ),
    );
  }

  Widget _defaultPlaceholder(BuildContext context) =>
      ColoredBox(color: StashTokens.of(context).surfaceMuted);

  Widget _defaultError(BuildContext context) {
    final tokens = StashTokens.of(context);
    return ColoredBox(
      color: tokens.surfaceMuted,
      child: Center(
        child: Icon(Icons.broken_image_outlined, color: tokens.textTertiary),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(activeServerSessionProvider);
    if (widget.url.isEmpty || session == null) {
      return widget.invalid ?? _defaultInvalid(context);
    }
    final imageUrl = sanitizedMediaUrlString(
      widget.url,
      baseUrl: session.baseUrl,
    );
    if (imageUrl.isEmpty ||
        !mediaUrlBelongsToServer(imageUrl, session.baseUrl)) {
      return widget.invalid ?? _defaultInvalid(context);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final layoutWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final decodeWidth = computeStashDecodeWidth(
          context,
          layoutWidth,
          scale: widget.decodeScale,
          cap: widget.decodeCap,
        );
        final cacheKey = '${session.id}:$imageUrl';
        final provider = buildStashImageProvider(
          imageUrl: imageUrl,
          cacheKey: cacheKey,
          apiKey: session.apiKey,
          decodeWidth: decodeWidth,
        );
        Future<void> retry() async {
          await evictStashImage(
            imageUrl: imageUrl,
            cacheKey: cacheKey,
            apiKey: session.apiKey,
            decodeWidth: decodeWidth,
          );
          if (mounted) setState(() => _attempt++);
        }

        final image = Image(
          key: ValueKey('${session.id}:$imageUrl:$_attempt'),
          image: provider,
          fit: widget.fit,
          alignment: widget.alignment,
          filterQuality: FilterQuality.low,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (frame == null) {
              return widget.placeholder ?? _defaultPlaceholder(context);
            }
            return child;
          },
          errorBuilder: (context, error, stackTrace) =>
              widget.errorBuilder?.call(context, retry) ??
              _defaultError(context),
        );
        if (constraints.hasBoundedWidth && constraints.hasBoundedHeight) {
          return SizedBox.expand(child: image);
        }
        return image;
      },
    );
  }
}
