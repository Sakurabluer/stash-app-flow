import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:stash_mobile/app/app.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _Server extends ServerSessionController {
  @override
  Future<ServerConnectionState> build() async => const ServerConnectionState(
    servers: [],
    activeSession: ServerSession(
      server: SavedServer(
        id: 'test',
        name: 'test',
        baseUrl: 'http://test',
        version: '0.31.1',
        sceneCount: 1,
        tagCount: 0,
      ),
      apiKey: 'test',
    ),
  );
}

class _Directory extends DirectoryController {
  @override
  DirectoryState build() => DirectoryState(
    loading: false,
    index: DirectoryIndex(
      videos: {
        '1': DirectoryVideo(
          id: '1',
          createdAt: '',
          paths: ['/pictures/a.mp4'],
        ),
      },
      scanRoots: ['/pictures'],
      updatedAt: DateTime.utc(2026),
      folders: const [
        ServerFolder(id: '10', path: '/pictures'),
        ServerFolder(id: '11', path: '/pictures/sub'),
      ],
    ),
  );
}

class _Scan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

class _Library extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    items: [],
    total: 0,
    page: 1,
    isLoadingMore: false,
    sort: 'created_at',
    direction: 'DESC',
  );
}

class _Images extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

class _Api extends StashApiClient {
  _Api() : super(baseUrl: 'http://test', apiKey: 'test');

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async =>
      ids.map((_) => _scene()).toList();
}

Scene _scene() => Scene.fromJson({
  'id': '1',
  'title': '示例视频',
  'files': [
    {
      'basename': 'a.mp4',
      'path': '/pictures/a.mp4',
      'duration': 60,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverSessionProvider.overrideWith(_Server.new),
        scanProvider.overrideWith(_Scan.new),
        directoryProvider.overrideWith(_Directory.new),
        directoryImagesProvider.overrideWith(_Images.new),
        directoryImageCountProvider.overrideWith((ref, arg) async => 0),
        folderImageCountsProvider.overrideWith(
          (ref, arg) async => {'/pictures': 0, '/pictures/sub': 0},
        ),
        recentScenesProvider.overrideWith(
          (ref) async => ScenePage(items: [_scene()], total: 1),
        ),
        recommendedScenesProvider.overrideWith(
          (ref) async => const ScenePage(items: [], total: 0),
        ),
        continueWatchingProvider.overrideWith(
          (ref) async => const <Scene>[],
        ),
        featuredSceneProvider.overrideWith((ref) async => null),
        libraryProvider.overrideWith(_Library.new),
        stashApiProvider.overrideWithValue(_Api()),
      ],
      child: const StashApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openSameDirectory(WidgetTester tester) async {
  await tester.tap(find.byTooltip('查看详情'));
  await tester.pumpAndSettle();
  expect(find.text('同目录视频'), findsOneWidget);
  await tester.tap(find.text('同目录视频'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'same-directory entry pushes a directory above the scene detail',
    (tester) async {
      await _pumpApp(tester);
      await _openSameDirectory(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('当前视频'), findsOneWidget);
      expect(find.text('1 部视频（本层）'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      final context = tester.element(find.byType(Scaffold).first);
      expect(
        GoRouter.of(context).routerDelegate.state.uri,
        Uri.parse('/browse/directory?path=%2Fpictures&scene=1'),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('同目录视频'), findsOneWidget);
      expect(find.text('按目录浏览视频和图片'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'nested navigation inside the pushed directory returns step by step to the detail',
    (tester) async {
      await _pumpApp(tester);
      await _openSameDirectory(tester);

      await tester.tap(find.text('sub'));
      await tester.pumpAndSettle();
      expect(find.text('当前视频'), findsNothing);
      final context = tester.element(find.byType(Scaffold).first);
      expect(
        GoRouter.of(context).routerDelegate.state.uri,
        Uri.parse('/browse/directory?path=%2Fpictures%2Fsub'),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('当前视频'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('同目录视频'), findsOneWidget);
      expect(find.text('按目录浏览视频和图片'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
