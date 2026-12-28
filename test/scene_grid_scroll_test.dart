import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';
import 'package:stash_mobile/shared/widgets/scene_widgets.dart';

Scene _scene(int index) => Scene.fromJson({
  'id': '$index',
  'title': '示例视频 $index',
  'files': [
    {
      'basename': 'sample-$index.mp4',
      'path': '/media/sample-$index.mp4',
      'duration': 1800,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://a.test',
    version: '0.31.1',
    sceneCount: 0,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

class _DirectoryApi extends StashApiClient {
  _DirectoryApi() : super(baseUrl: 'http://a.test', apiKey: 'test-only');

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async => [
    for (final id in ids)
      Scene.fromJson({
        'id': id,
        'title': '视频 $id',
        'files': [
          {
            'basename': '$id.mp4',
            'path': '/media/$id.mp4',
            'duration': 1800,
            'width': 1920,
            'height': 1080,
          },
        ],
        'paths': <String, dynamic>{},
      }),
  ];

  @override
  Future<Map<String, int>> imageCounts(
    Map<String, Map<String, dynamic>> scopes,
  ) async => {for (final key in scopes.keys) key: 0};
}

class _Directory extends DirectoryController {
  @override
  DirectoryState build() => DirectoryState(
    loading: false,
    complete: true,
    index: DirectoryIndex(
      videos: {
        for (var i = 1; i <= 30; i++)
          'v$i': DirectoryVideo(
            id: 'v$i',
            createdAt: '',
            paths: ['/media/v$i.mp4'],
          ),
      },
      scanRoots: const ['/media'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '1', path: '/media')],
    ),
  );
}

class _IdleScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

class _EmptyFavorites extends FavoritesController {
  @override
  Future<Set<String>> build() async => const <String>{};
}

class _EmptyImages extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

void main() {
  testWidgets('scrolling SceneSliverGrid does not rebuild existing cards', (
    tester,
  ) async {
    tester.view.reset();
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scenes = List.generate(200, _scene);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeServerSessionProvider.overrideWithValue(_session())],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: Scaffold(
            body: LayoutBuilder(
              builder: (context, constraints) => CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    sliver: SceneSliverGrid(
                      scenes: scenes,
                      crossAxisExtent: constraints.maxWidth - 32,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final rebuiltCards = <Element>{};
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is SceneCard && builtOnce) {
        rebuiltCards.add(element);
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    scroll.jumpTo(120);
    await tester.pump();
    expect(rebuiltCards, isEmpty, reason: '滚动不应驱动网格 builder 重建已存在的卡片');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'scrolling directory video grid does not rebuild existing cards',
    (tester) async {
      tester.view.reset();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeServerSessionProvider.overrideWithValue(_session()),
            stashApiProvider.overrideWith((ref) => _DirectoryApi()),
            directoryProvider.overrideWith(_Directory.new),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImagesProvider.overrideWith(_EmptyImages.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 0),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const <String, int>{},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(path: '/media'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(SceneCard), findsWidgets);
      final scroll = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final controller = scroll.controller!;

      final rebuiltCards = <Element>{};
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is SceneCard && builtOnce) {
          rebuiltCards.add(element);
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      controller.jumpTo(120);
      await tester.pump();
      expect(rebuiltCards, isEmpty, reason: '滚动不应驱动目录网格重建已存在的卡片');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
