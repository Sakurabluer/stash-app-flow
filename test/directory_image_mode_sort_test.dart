import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';

class _Api extends StashApiClient {
  _Api() : super(baseUrl: 'http://test.test', apiKey: 'test-only');
  int sceneRequests = 0;

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    sceneRequests++;
    return ids.map(_scene).toList();
  }

  @override
  Future<Map<String, int>> imageCounts(
    Map<String, Map<String, dynamic>> scopes,
  ) async => {for (final key in scopes.keys) key: 0};
}

class _MutableDirectory extends DirectoryController {
  _MutableDirectory(this.initial);
  final DirectoryState initial;

  @override
  DirectoryState build() => initial;

  void update(DirectoryState next) {
    state = next;
  }
}

class _IdleScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

Scene _scene(String id) => Scene.fromJson({
  'id': id,
  'title': id,
  'files': [
    {
      'basename': '$id.mp4',
      'path': '/media/$id.mp4',
      'duration': 60,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

DirectoryIndex _index() => DirectoryIndex(
  videos: {
    'v1': DirectoryVideo(id: 'v1', createdAt: '', paths: ['/media/a.mp4']),
    'v2': DirectoryVideo(id: 'v2', createdAt: '', paths: ['/media/b.mp4']),
  },
  scanRoots: const ['/media'],
  updatedAt: DateTime.utc(2026),
  folders: const [ServerFolder(id: '1', path: '/media')],
);

void main() {
  testWidgets(
    'switching directory to image mode and changing image sort does not compute video ids',
    (tester) async {
      final api = _Api();
      var sceneIdsCalls = 0;
      final controller = _MutableDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _CountingIndex(
            videos: _index().videos,
            scanRoots: _index().scanRoots,
            updatedAt: _index().updatedAt,
            folders: _index().folders,
            onSceneIds: () => sceneIdsCalls++,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(() => _EmptyFavorites()),
            directoryImageCountProvider.overrideWith((ref, arg) async => 2),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const {'/media': 0},
            ),
            directoryImagesProvider.overrideWith(_Images.new),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(path: '/media'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Entering the directory computes video IDs once for video mode.
      final initialCalls = sceneIdsCalls;
      expect(initialCalls, greaterThan(0));

      await tester.tap(find.text('图片 2'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(sceneIdsCalls, initialCalls);

      await tester.tap(find.byTooltip('排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文件名（自然排序）'));
      await tester.pumpAndSettle();
      expect(sceneIdsCalls, initialCalls);

      await tester.tap(find.byTooltip('排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换为降序'));
      await tester.pumpAndSettle();
      expect(sceneIdsCalls, initialCalls);

      await tester.tap(find.text('视频 2'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(sceneIdsCalls, greaterThan(initialCalls));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}

class _CountingIndex extends DirectoryIndex {
  _CountingIndex({
    required super.videos,
    required super.scanRoots,
    required super.updatedAt,
    super.folders,
    required this.onSceneIds,
  });

  final void Function() onSceneIds;

  @override
  List<String> sceneIds(
    String path, {
    bool recursive = false,
    bool byDate = false,
    bool descending = false,
    Iterable<String> hidden = const [],
  }) {
    onSceneIds();
    return super.sceneIds(
      path,
      recursive: recursive,
      byDate: byDate,
      descending: descending,
      hidden: hidden,
    );
  }
}

class _Images extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      DirectoryImagesState(
        items: const [
          StashImage(
            id: 'i1',
            title: '图1',
            thumbnailUrl: '',
            imageUrl: '',
            width: 640,
            height: 480,
            filePaths: ['/media/1.jpg'],
          ),
        ],
        total: 1,
        offset: 1,
      );
}

class _EmptyFavorites extends FavoritesController {
  @override
  Future<Set<String>> build() async => const <String>{};
}
