import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:stash_mobile/shared/models/tag_media.dart';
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
          createdAt: '2026-01-01T00:00:00Z',
          paths: ['/pictures/sub/a.mp4'],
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
      DirectoryImagesState(
        items: [
          StashImage(
            id: 'img1',
            title: 'pic.jpg',
            thumbnailUrl: '',
            imageUrl: '',
            width: 10,
            height: 10,
            filePaths: [
              arg.path == '/pictures/sub'
                  ? '/pictures/sub/pic.jpg'
                  : '/pictures/pic.jpg',
            ],
          ),
        ],
        total: 1,
        offset: 1,
      );
}

class _Api extends StashApiClient {
  _Api() : super(baseUrl: 'http://test', apiKey: 'test');

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async =>
      ids.map(_scene).toList();

  @override
  Future<Scene?> findScene(String id) async => _scene(id);
}

Scene _scene(String id) => Scene.fromJson({
  'id': id,
  'title': '示例视频 $id',
  'files': [
    {
      'basename': 'a.mp4',
      'path': '/pictures/sub/a.mp4',
      'duration': 60,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{'stream': 'http://test/stream/$id'},
});

String _uri(WidgetTester tester) => GoRouter.of(
  tester.element(find.byType(Scaffold).first),
).routerDelegate.state.uri.toString();

/// 模拟 Android 预测性返回手势（侧边滑动）从开始、更新到提交。
Future<void> _predictiveBack(WidgetTester tester) async {
  final codec = const StandardMethodCodec();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  Future<void> send(String method, [Map<String, Object?>? arguments]) async {
    await messenger.handlePlatformMessage(
      'flutter/backgesture',
      codec.encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await tester.pump();
  }

  await send('startBackGesture', <String, Object?>{
    'touchOffset': [10.0, 600.0],
    'progress': 0.1,
    'swipeEdge': 0,
  });
  await send('updateBackGestureProgress', <String, Object?>{
    'touchOffset': [600.0, 600.0],
    'progress': 1.0,
    'swipeEdge': 0,
  });
  await send('commitBackGesture');
  await tester.pumpAndSettle();
}

Future<void> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverSessionProvider.overrideWith(_Server.new),
        scanProvider.overrideWith(_Scan.new),
        directoryProvider.overrideWith(_Directory.new),
        directoryImagesProvider.overrideWith(_Images.new),
        directoryImageCountProvider.overrideWith((ref, arg) async => 1),
        folderImageCountsProvider.overrideWith(
          (ref, arg) async => {'/pictures': 1, '/pictures/sub': 1},
        ),
        recentScenesProvider.overrideWith(
          (ref) async => ScenePage(items: [_scene('1')], total: 1),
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

Future<void> _openNestedDirectory(WidgetTester tester) async {
  final nav = find.byType(NavigationBar);
  await tester.tap(find.descendant(of: nav, matching: find.text('全部')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('/pictures'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('sub'));
  await tester.pumpAndSettle();
  expect(_uri(tester), '/all/directory?path=%2Fpictures%2Fsub');
}

void main() {
  testWidgets('预测性返回从目录内视频详情回到当前目录而非上级目录', (tester) async {
    await _pumpApp(tester);
    await _openNestedDirectory(tester);

    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();
    expect(_uri(tester), '/scenes/1');

    await _predictiveBack(tester);

    expect(_uri(tester), '/all/directory?path=%2Fpictures%2Fsub');
    expect(find.text('1 部视频（本层）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('预测性返回从目录内图片查看器回到当前目录而非上级目录', (tester) async {
    await _pumpApp(tester);
    await _openNestedDirectory(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, '图片 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('pic.jpg'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 1'), findsOneWidget);

    await _predictiveBack(tester);

    expect(_uri(tester), '/all/directory?path=%2Fpictures%2Fsub');
    expect(find.text('1 / 1'), findsNothing);
    expect(find.text('1 张图片（本层）'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 再返回一次才退到上级目录。
    await _predictiveBack(tester);
    expect(_uri(tester), '/all/directory?path=%2Fpictures');
  });

  testWidgets('预测性返回在底栏子页逐级返回，不跳过当前目录', (tester) async {
    await _pumpApp(tester);
    await _openNestedDirectory(tester);

    await _predictiveBack(tester);
    expect(_uri(tester), '/all/directory?path=%2Fpictures');

    await _predictiveBack(tester);
    expect(_uri(tester), '/all');
    expect(find.text('按目录浏览视频和图片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('根导航页面的预测性返回仍可用', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.byTooltip('查看详情'));
    await tester.pumpAndSettle();
    expect(_uri(tester), '/scenes/1');

    await _predictiveBack(tester);

    expect(_uri(tester), '/home');
    expect(find.text('STASH FLOW'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
