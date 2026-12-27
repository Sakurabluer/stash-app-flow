import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 清理图片缓存的结果；磁盘缓存失败时内存缓存仍已清理。
class ImageCacheClearResult {
  const ImageCacheClearResult({required this.diskCleared, this.error});
  final bool diskCleared;
  final String? error;
}

/// 只清理图片缓存：Flutter 内存图片缓存与 cached_network_image 的磁盘缓存。
/// 不会删除 SharedPreferences 中的服务器、收藏、目录快照、扫描任务或安全存储密钥。
Future<ImageCacheClearResult> clearStashImageCache({
  Future<void> Function()? clearDisk,
}) async {
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.clear();
  imageCache.clearLiveImages();
  try {
    final clear = clearDisk ?? _clearDefaultDiskCache;
    await clear();
    return const ImageCacheClearResult(diskCleared: true);
  } catch (error) {
    return ImageCacheClearResult(diskCleared: false, error: error.toString());
  }
}

Future<void> _clearDefaultDiskCache() async {
  await CachedNetworkImageProvider.defaultCacheManager.emptyCache();
}

final imageCacheClearerProvider =
    Provider<Future<ImageCacheClearResult> Function()>((ref) {
      return clearStashImageCache;
    });
