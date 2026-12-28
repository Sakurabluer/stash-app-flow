import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/favorites/favorites_screen.dart';
import 'package:stash_mobile/features/home/home_screen.dart';
import 'package:stash_mobile/features/library/library_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/features/scene_detail/scene_detail_screen.dart';
import 'package:stash_mobile/features/search/search_screen.dart';
import 'package:stash_mobile/features/settings/settings_screen.dart';
import 'package:stash_mobile/features/tags/tag_browsing_screens.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';
import 'package:stash_mobile/shared/widgets/image_widgets.dart';

class _Scan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

class _Library extends LibraryController {
  @override
  Future<LibraryState> build() async => LibraryState(
    items: List.generate(4, _scene),
    total: 4,
    page: 1,
    isLoadingMore: false,
    sort: 'created_at',
    direction: 'DESC',
  );
}

class _Favorites extends FavoriteScenesController {
  @override
  Future<FavoriteScenesState> build() async =>
      FavoriteScenesState(items: List.generate(4, _scene), totalIds: 4);
}

class _Directory extends DirectoryController {
  @override
  DirectoryState build() => DirectoryState(
    loading: false,
    index: DirectoryIndex(
      videos: const {},
      scanRoots: const ['/media'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '1', path: '/media')],
    ),
  );
}

class _Images extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

Scene _scene(int index) => Scene.fromJson({
  'id': '$index',
  'title': '示例视频 $index',
  'resume_time': 40,
  'rating100': 80,
  'files': [
    {
      'basename': 'sample-$index.mp4',
      'path': '/media/sample-$index.mp4',
      'duration': 3660,
      'width': 3840,
      'height': 2160,
      'size': 1073741824,
    },
  ],
  'paths': <String, dynamic>{},
  'tags': [
    {'id': 't1', 'name': '示例标签一'},
    {'id': 't2', 'name': '示例标签二'},
  ],
});

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://a.test',
    version: '0.31.1',
    sceneCount: 4,
    tagCount: 2,
  ),
  apiKey: 'test-only',
);

const _image = StashImage(
  id: 'i1',
  title: '图片',
  thumbnailUrl: '',
  imageUrl: '',
  width: 640,
  height: 480,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  final overrides = <Override>[
    activeServerSessionProvider.overrideWith((ref) => _session()),
    scanProvider.overrideWith(_Scan.new),
    libraryProvider.overrideWith(_Library.new),
    favoriteScenesProvider.overrideWith(_Favorites.new),
    recentScenesProvider.overrideWith(
      (ref) async => ScenePage(items: List.generate(4, _scene), total: 4),
    ),
    recommendedScenesProvider.overrideWith(
      (ref) async => ScenePage(items: List.generate(2, _scene), total: 2),
    ),
    continueWatchingProvider.overrideWith(
      (ref) async => List.generate(2, _scene),
    ),
    featuredSceneProvider.overrideWith((ref) async => _scene(0)),
    directoryProvider.overrideWith(_Directory.new),
    directoryImageCountProvider.overrideWith((ref, arg) async => 2),
    folderImageCountsProvider.overrideWith(
      (ref, arg) async => const {'/media': 2},
    ),
    directoryImagesProvider.overrideWith(_Images.new),
    tagsProvider.overrideWith(
      (ref) async => const [
        MediaTag(id: 't1', name: '示例标签一', sceneCount: 3, imageCount: 1),
      ],
    ),
  ];

  Widget screen(Widget child, Size size, {double scale = 1.5}) => ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: buildStashTheme(),
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: child,
      ),
    ),
  );

  for (final size in const [Size(360, 800), Size(880, 412)]) {
    for (final scale in const [1.0, 1.5, 1.95]) {
      testWidgets(
        'screens fit ${size.width.toInt()}x${size.height.toInt()} at ${scale}x',
        (tester) async {
          tester.view.reset();
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final screens = <Widget>[
            const HomeScreen(),
            const SearchScreen(),
            const LibraryScreen(),
            const FavoritesScreen(),
            SceneDetailScreen(sceneId: '0', initialScene: _scene(0)),
            const TagListScreen(sceneCategoriesOnly: false),
            const DirectoryScreen(path: '/media'),
            const DirectoryScreen(path: '/media', recursive: true),
            const TagMediaScreen(
              tagId: 't1',
              tagName: '示例标签一',
              scenesOnly: false,
            ),
            const SettingsScreen(),
            const SingleImageViewer(image: _image),
          ];
          for (final target in screens) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(screen(target, size, scale: scale));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            expect(
              tester.takeException(),
              isNull,
              reason: '${target.runtimeType} at $size scale $scale',
            );
          }
        },
      );
    }
  }

  for (final size in const [Size(360, 800), Size(880, 412)]) {
    testWidgets(
      'favorite button stays tappable at ${size.width.toInt()}x${size.height.toInt()} 1.5x',
      (tester) async {
        tester.view.reset();
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.resetStatic();
        SharedPreferences.setMockInitialValues({});
        await tester.pumpWidget(screen(const FavoritesScreen(), size));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final button = find.byTooltip('收藏').first;
        expect(button.hitTestable(), findsOneWidget);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byTooltip('取消收藏'), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
