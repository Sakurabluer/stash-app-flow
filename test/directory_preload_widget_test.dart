import 'dart:async';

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
import 'package:stash_mobile/shared/widgets/image_widgets.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  int imageCountCalls = 0;
  int findImagesCalls = 0;
  int sceneRequests = 0;
  final List<List<String>> sceneRequestIds = [];
  final List<Map<String, dynamic>?> findImagesFilters = [];
  final Set<int> failingFindImagesCalls = {};
  List<StashImage> images = const [];
  Completer<void>? findImagesGate;

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    sceneRequests++;
    sceneRequestIds.add(List.of(ids));
    return [
      for (final id in ids)
        Scene.fromJson({
          'id': id,
          'title': '视频 $id',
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
        }),
    ];
  }

  @override
  Future<Map<String, int>> imageCounts(
    Map<String, Map<String, dynamic>> scopes,
  ) async {
    imageCountCalls++;
    return {for (final key in scopes.keys) key: 0};
  }

  @override
  Future<ImagePage> findImages({
    int page = 1,
    int perPage = 30,
    String? tagId,
    String? query,
    Map<String, dynamic>? imageFilter,
    String sort = 'created_at',
    String direction = 'DESC',
  }) async {
    findImagesCalls++;
    findImagesFilters.add(imageFilter);
    final gate = findImagesGate;
    if (gate != null) await gate.future;
    if (failingFindImagesCalls.contains(findImagesCalls)) {
      throw const StashApiException('隐藏范围加载失败');
    }
    return ImagePage(items: images, total: images.length);
  }
}

class _IdleScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

class _EmptyFavorites extends FavoritesController {
  @override
  Future<Set<String>> build() async => const <String>{};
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

class _ControlledRefreshDirectory extends DirectoryController {
  _ControlledRefreshDirectory(this.initial);
  final DirectoryState initial;

  int refreshes = 0;
  Completer<void>? pending;
  DirectoryState? nextState;
  String? nextError;

  @override
  DirectoryState build() => initial;

  @override
  Future<void> refresh() {
    refreshes++;
    state = state.copyWith(loading: true, error: null);
    final completer = pending ??= Completer<void>();
    return completer.future.then((_) {
      final next = nextState;
      if (next != null) {
        state = next;
      } else if (nextError != null) {
        state = state.copyWith(loading: false, error: nextError);
      } else {
        state = state.copyWith(loading: false);
      }
      pending = null;
    });
  }
}

final _updatedAt = DateTime(2026, 1, 2, 9, 5);

DirectoryIndex _treeIndex({
  List<ServerFolder> folders = const [
    ServerFolder(id: '1', path: '/media'),
    ServerFolder(id: '2', path: '/media/sub'),
    ServerFolder(id: '3', path: '/media/secret'),
  ],
}) => DirectoryIndex(
  videos: const {},
  scanRoots: const ['/media'],
  updatedAt: _updatedAt,
  folders: folders,
);

DirectoryIndex _completeIndex() => DirectoryIndex(
  videos: {
    'v1': DirectoryVideo(
      id: 'v1',
      createdAt: '',
      paths: const ['/media/a.mp4'],
    ),
    'v2': DirectoryVideo(
      id: 'v2',
      createdAt: '',
      paths: const ['/media/b.mp4'],
    ),
    'v3': DirectoryVideo(
      id: 'v3',
      createdAt: '',
      paths: const ['/media/sub/c.mp4'],
    ),
  },
  scanRoots: const ['/media'],
  updatedAt: _updatedAt,
  folders: const [
    ServerFolder(id: '1', path: '/media'),
    ServerFolder(id: '2', path: '/media/sub'),
    ServerFolder(id: '3', path: '/media/secret'),
  ],
);

DirectoryIndex _videoIndex(List<(String, String)> rows) => DirectoryIndex(
  videos: {
    for (final row in rows)
      row.$1: DirectoryVideo(
        id: row.$1,
        createdAt: '',
        paths: [row.$2],
      ),
  },
  scanRoots: const ['/media'],
  updatedAt: _updatedAt,
  folders: const [ServerFolder(id: '1', path: '/media')],
);

Scene _scene() => Scene.fromJson({
  'id': 'v1',
  'title': '示例视频',
  'files': [
    {
      'basename': 'a.mp4',
      'path': '/media/a.mp4',
      'duration': 60,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

StashImage _image(String id, String title, String path) => StashImage(
  id: id,
  title: title,
  thumbnailUrl: '',
  imageUrl: '',
  width: 640,
  height: 480,
  filePaths: [path],
);

Future<void> _pumpFrames(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
  int attempts = 300,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 10));
  }
  fail('条件未满足：$reason');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void expectNoLoadingChrome() {
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('正在更新目录'), findsNothing);
    expect(find.textContaining('正在统计'), findsNothing);
    expect(find.textContaining('正在准备'), findsNothing);
    expect(find.text('目录加载中…'), findsNothing);
  }

  testWidgets(
    '无缓存进入全部：中性占位 -> 仅目录树过滤隐藏并显示常用目录与省略计数 -> 完整索引显示数字',
    (tester) async {
      final api = _FakeApi();
      final controller = _MutableDirectory(
        const DirectoryState(loading: true, complete: false),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 3),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const {'/media': 3, '/media/sub': 1},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(),
          ),
        ),
      );
      await tester.pump();

      // index == null: neutral placeholder only, no zero or progress chrome.
      expect(find.text('目录加载中…'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.textContaining('视频 0'), findsNothing);
      expect(find.textContaining('图片 0'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('正在更新目录'), findsNothing);
      expect(find.textContaining('正在统计'), findsNothing);
      expect(find.textContaining('正在准备'), findsNothing);
      expect(find.textContaining('正在加载'), findsNothing);

      // Tree-only state: roots, pinned, hidden filter and unknown counts.
      controller.update(
        DirectoryState(
          loading: true,
          complete: false,
          index: _treeIndex(),
          pinned: const {'/media'},
          hidden: const {'/media/secret'},
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('目录加载中…'), findsNothing);
      expect(find.text('常用目录'), findsOneWidget);
      expect(find.text('媒体根目录'), findsOneWidget);
      expect(find.text('/media'), findsWidgets);
      expect(find.text('/media/secret'), findsNothing);
      expect(
        find.text('视频 … · 图片 …（含子目录）'),
        findsWidgets,
      );
      expect(find.text('0'), findsNothing);
      expect(find.textContaining('视频 0'), findsNothing);
      expect(find.textContaining('图片 0'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('正在更新目录'), findsNothing);
      expect(find.textContaining('正在统计'), findsNothing);

      // Complete snapshot: real numbers and update time appear.
      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
          pinned: const {'/media'},
          hidden: const {'/media/secret'},
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);
      expect(find.text('/media/secret'), findsNothing);
      expect(find.text('目录加载中…'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '目录页仅目录树阶段：面包屑、子目录、隐藏过滤与省略计数可用，内容显示中性占位，完成后显示视频和数字',
    (tester) async {
      final api = _FakeApi();
      var imageCountCalls = 0;
      var folderCountCalls = 0;
      final controller = _MutableDirectory(
        const DirectoryState(loading: true, complete: false),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async {
              imageCountCalls++;
              return 3;
            }),
            folderImageCountsProvider.overrideWith((ref, arg) async {
              folderCountCalls++;
              return const {'/media/sub': 1};
            }),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(path: '/media'),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('目录加载中…'), findsOneWidget);

      controller.update(
        DirectoryState(
          loading: true,
          complete: false,
          index: _treeIndex(),
          hidden: const {'/media/secret'},
        ),
      );
      await _pumpFrames(tester);

      // Breadcrumbs and children.
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('子目录'), findsOneWidget);
      expect(find.text('sub'), findsOneWidget);
      expect(find.text('secret'), findsNothing);
      // Unknown counts shown as ellipsis, never zero.
      expect(find.text('全部视频 …'), findsOneWidget);
      expect(find.text('全部图片 …'), findsOneWidget);
      expect(find.text('视频 …'), findsOneWidget);
      expect(find.text('图片 …'), findsOneWidget);
      expect(find.text('视频 … · 图片 …（含子目录）'), findsOneWidget);
      expect(find.text('内容加载中…'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('正在更新目录'), findsNothing);
      expect(find.textContaining('正在统计'), findsNothing);
      expect(imageCountCalls, 0);
      expect(folderCountCalls, 0);
      expect(api.imageCountCalls, 0);

      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
          hidden: const {'/media/secret'},
        ),
      );
      await _pumpFrames(tester, 30);

      expect(find.text('内容加载中…'), findsNothing);
      expect(find.text('全部视频 3'), findsOneWidget);
      expect(find.text('全部图片 3'), findsOneWidget);
      expect(find.text('视频 2'), findsOneWidget);
      expect(find.text('图片 3'), findsOneWidget);
      expect(find.text('2 部视频（本层）'), findsOneWidget);
      expect(find.text('视频 1 · 图片 1（含子目录）'), findsOneWidget);
      expect(imageCountCalls, greaterThan(0));
      expect(folderCountCalls, greaterThan(0));
      expect(api.sceneRequests, greaterThan(0));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '已有快照刷新期间保留原内容和更新时间，不出现整页加载态；失败保留原内容并显示重试刷新',
    (tester) async {
      final controller = _ControlledRefreshDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(_FakeApi()),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 3),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const {'/media': 3, '/media/sub': 1},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);
      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);

      final pending = controller.refresh();
      await _pumpFrames(tester);

      // Refreshing with a snapshot keeps original content and timestamp.
      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);
      expectNoLoadingChrome();

      controller.nextError = 'offline';
      controller.pending!.complete();
      await pending;
      await _pumpFrames(tester);

      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);
      expect(find.text('offline · 重试刷新'), findsOneWidget);
      expectNoLoadingChrome();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '已有完整索引下拉刷新不清空内容，加载中再次下拉不重复调用 refresh',
    (tester) async {
      final controller = _ControlledRefreshDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(_FakeApi()),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 3),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const {'/media': 3, '/media/sub': 1},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);

      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.refreshes, 1);
      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);
      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(find.text('目录加载中…'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('正在更新目录'), findsNothing);

      // Pull again while the first refresh is still pending.
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.refreshes, 1);
      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);

      controller.pending!.complete();
      await tester.pumpAndSettle();
      expect(controller.refreshes, 1);
      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(find.text('目录更新：1/2 09:05'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('同目录入口在仅目录树或索引为空时不显示正在统计和 0，完整索引显示本层数量', (
    tester,
  ) async {
    final controller = _MutableDirectory(
      const DirectoryState(loading: true, complete: false),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          directoryProvider.overrideWith(() => controller),
          scanProvider.overrideWith(_IdleScan.new),
        ],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: Scaffold(body: SameDirectoryEntry(scene: _scene())),
        ),
      ),
    );
    await tester.pump();

    // Index is still null.
    expect(find.text('同目录视频'), findsOneWidget);
    expect(find.textContaining('正在统计'), findsNothing);
    expect(find.textContaining(' 0 '), findsNothing);
    expect(find.textContaining('0 部视频'), findsNothing);
    expect(find.text('media · …'), findsOneWidget);

    controller.update(
      DirectoryState(
        loading: true,
        complete: false,
        index: _treeIndex(),
      ),
    );
    await _pumpFrames(tester);
    expect(find.textContaining('正在统计'), findsNothing);
    expect(find.textContaining('0 部视频'), findsNothing);
    expect(find.text('media · …'), findsOneWidget);

    controller.update(
      DirectoryState(
        loading: false,
        complete: true,
        index: _completeIndex(),
      ),
    );
    await _pumpFrames(tester);
    expect(find.text('media · 2 部视频（本层）'), findsOneWidget);
    expect(find.textContaining('正在统计'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    '目录页刷新保留已加载视频窗口；顺序变化后重新加载且不崩溃',
    (tester) async {
      final api = _FakeApi();
      final controller = _MutableDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _videoIndex(const [
            ('v1', '/media/v1.mp4'),
            ('v2', '/media/v2.mp4'),
            ('v3', '/media/v3.mp4'),
          ]),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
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
      await _pumpUntil(
        tester,
        () => api.sceneRequests == 1 && find.text('v1').evaluate().isNotEmpty,
        reason: '首批视频详情应加载完成',
      );
      await _pumpFrames(tester);
      expect(api.sceneRequestIds.single, ['v1', 'v2', 'v3']);
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(find.text('v3'), findsOneWidget);
      expect(find.text('3 部视频（本层）'), findsOneWidget);
      expect(find.text('已加载 3 部'), findsOneWidget);

      // 刷新时替换为顺序相同的新索引对象：保留已加载窗口，不重新请求。
      final sameOrder = _videoIndex(const [
        ('v1', '/media/v1.mp4'),
        ('v2', '/media/v2.mp4'),
        ('v3', '/media/v3.mp4'),
      ]);
      controller.update(
        DirectoryState(
          loading: true,
          complete: true,
          index: sameOrder,
        ),
      );
      await _pumpFrames(tester);
      expect(api.sceneRequests, 1, reason: '同顺序快照不应重新请求视频详情');
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(find.text('v3'), findsOneWidget);
      expect(find.text('已加载 3 部'), findsOneWidget);
      expect(find.text('已加载 0 部'), findsNothing);

      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: sameOrder,
        ),
      );
      await _pumpFrames(tester);
      expect(api.sceneRequests, 1);
      expect(find.text('已加载 3 部'), findsOneWidget);
      expect(find.text('已加载 0 部'), findsNothing);
      expect(find.text('目录加载中…'), findsNothing);
      expect(find.text('内容加载中…'), findsNothing);

      // 顺序变化（插入新视频导致窗口不匹配）：重新加载新窗口且不崩溃。
      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _videoIndex(const [
            ('v0', '/media/v0.mp4'),
            ('v1', '/media/v1.mp4'),
            ('v2', '/media/v2.mp4'),
            ('v3', '/media/v3.mp4'),
          ]),
        ),
      );
      await _pumpUntil(
        tester,
        () => api.sceneRequests == 2 && find.text('v0').evaluate().isNotEmpty,
        reason: '顺序变化后应按新窗口重新加载',
      );
      await _pumpFrames(tester);
      expect(api.sceneRequestIds.last, ['v0', 'v1', 'v2', 'v3']);
      expect(find.text('v0'), findsOneWidget);
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v3'), findsOneWidget);
      expect(find.text('4 部视频（本层）'), findsOneWidget);
      expect(find.text('已加载 4 部'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '图片标签页刷新挂起期间保留旧图片，不显示加载态，放行后静默替换',
    (tester) async {
      final api = _FakeApi()
        ..images = const [
          StashImage(
            id: 'i1',
            title: '第1张',
            thumbnailUrl: '',
            imageUrl: '',
            width: 640,
            height: 480,
            filePaths: ['/media/第1张.jpg'],
          ),
          StashImage(
            id: 'i2',
            title: '第2张',
            thumbnailUrl: '',
            imageUrl: '',
            width: 640,
            height: 480,
            filePaths: ['/media/第2张.jpg'],
          ),
        ];
      final controller = _MutableDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _videoIndex(const [('v1', '/media/v1.mp4')]),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 2),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const <String, int>{},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(path: '/media', images: true),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => api.findImagesCalls == 1 && find.text('第1张').evaluate().isNotEmpty,
        reason: '图片列表应加载完成',
      );
      await _pumpFrames(tester);
      expect(find.text('第1张'), findsOneWidget);
      expect(find.text('第2张'), findsOneWidget);
      expect(find.byType(StashImageCard), findsNWidgets(2));
      expect(find.text('2 张图片（本层）'), findsOneWidget);

      // 刷新时新图片请求挂起，期间保留旧卡片且不出现加载态。
      final gate = Completer<void>();
      api.findImagesGate = gate;
      controller.update(
        DirectoryState(
          loading: true,
          complete: true,
          index: _videoIndex(const [
            ('v1', '/media/v1.mp4'),
            ('v2', '/media/v2.mp4'),
          ]),
        ),
      );
      await _pumpUntil(
        tester,
        () => api.findImagesCalls == 2,
        reason: '刷新应发起新的图片请求',
      );
      await _pumpFrames(tester);
      expect(find.text('第1张'), findsOneWidget);
      expect(find.text('第2张'), findsOneWidget);
      expect(find.byType(StashImageCard), findsNWidgets(2));
      expect(find.text('正在加载图片…'), findsNothing);
      expect(find.text('正在准备当前范围的文件名排序…'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      api.images = const [
        StashImage(
          id: 'i3',
          title: '第3张',
          thumbnailUrl: '',
          imageUrl: '',
          width: 640,
          height: 480,
          filePaths: ['/media/第3张.jpg'],
        ),
      ];
      gate.complete();
      await _pumpUntil(
        tester,
        () => find.text('第3张').evaluate().isNotEmpty,
        reason: '放行后应替换为新图片',
      );
      await _pumpFrames(tester);
      expect(find.text('第1张'), findsNothing);
      expect(find.text('第2张'), findsNothing);
      expect(find.text('第3张'), findsOneWidget);
      expect(find.byType(StashImageCard), findsOneWidget);
      expect(find.text('1 张图片（本层）'), findsOneWidget);
      expect(find.text('正在加载图片…'), findsNothing);
      expect(find.text('正在准备当前范围的文件名排序…'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '隐藏目录变化后图片标签页加载期间不显示隐藏范围旧图，放行后只显示可见图片',
    (tester) async {
      final api = _FakeApi()
        ..images = [
          _image('i1', '可见图片A', '/media/a.jpg'),
          _image('i2', '隐藏图片B', '/media/secret/b.jpg'),
        ];
      final controller = _MutableDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 2),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const <String, int>{},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(
              path: '/media',
              recursive: true,
              images: true,
            ),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            api.findImagesCalls == 1 &&
            find.text('可见图片A').evaluate().isNotEmpty,
        reason: '初始图片列表应加载完成',
      );
      await _pumpFrames(tester);
      expect(find.text('可见图片A'), findsOneWidget);
      expect(find.text('隐藏图片B'), findsOneWidget);
      expect(find.byType(StashImageCard), findsNWidgets(2));

      // 隐藏范围变化后新请求挂起，加载期间不得继续展示隐藏范围旧图。
      final gate = Completer<void>();
      api.findImagesGate = gate;
      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
          hidden: const {'/media/secret'},
        ),
      );
      await _pumpUntil(
        tester,
        () => api.findImagesCalls == 2,
        reason: '隐藏变化应发起新的图片请求',
      );
      await _pumpFrames(tester);
      expect(find.text('隐藏图片B'), findsNothing);
      expect(find.byType(StashImageCard), findsNothing);
      expect(find.text('正在加载图片…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      api.images = [_image('i1', '可见图片A', '/media/a.jpg')];
      gate.complete();
      await _pumpUntil(
        tester,
        () => find.text('可见图片A').evaluate().isNotEmpty,
        reason: '放行后应只显示可见图片',
      );
      await _pumpFrames(tester);
      expect(find.text('可见图片A'), findsOneWidget);
      expect(find.text('隐藏图片B'), findsNothing);
      expect(find.byType(StashImageCard), findsOneWidget);
      expect(find.text('1 张图片（含子目录）'), findsOneWidget);
      expect(find.text('正在加载图片…'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '隐藏目录变化后图片请求失败：显示错误提示且不显示隐藏范围旧图',
    (tester) async {
      final api = _FakeApi()
        ..images = [
          _image('i1', '可见图片A', '/media/a.jpg'),
          _image('i2', '隐藏图片B', '/media/secret/b.jpg'),
        ];
      final controller = _MutableDirectory(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 2),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const <String, int>{},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(
              path: '/media',
              recursive: true,
              images: true,
            ),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            api.findImagesCalls == 1 &&
            find.text('隐藏图片B').evaluate().isNotEmpty,
        reason: '初始图片列表应加载完成',
      );
      await _pumpFrames(tester);
      expect(find.text('可见图片A'), findsOneWidget);
      expect(find.text('隐藏图片B'), findsOneWidget);

      api.failingFindImagesCalls.add(2);
      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
          hidden: const {'/media/secret'},
        ),
      );
      await _pumpUntil(
        tester,
        () => find.text('图片加载失败：隐藏范围加载失败').evaluate().isNotEmpty,
        reason: '隐藏变化后请求失败应显示错误提示',
      );
      await _pumpFrames(tester);
      expect(api.findImagesCalls, 2);
      expect(find.text('图片加载失败：隐藏范围加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('隐藏图片B'), findsNothing);
      expect(find.text('可见图片A'), findsNothing);
      expect(find.byType(StashImageCard), findsNothing);
      expect(find.text('正在加载图片…'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '纯图片目录仅目录树阶段保持视频占位，完整索引到达后自动切到图片模式与添加时间降序',
    (tester) async {
      final api = _FakeApi()
        ..images = [_image('i1', '图片1', '/media/pic.jpg')];
      final controller = _MutableDirectory(
        DirectoryState(
          loading: true,
          complete: false,
          index: _treeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 1),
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
      await _pumpFrames(tester);

      // 仅目录树阶段不自动切换：仍是视频模式、文件名升序，显示中性占位。
      expect(find.text('文件名 ↑'), findsOneWidget);
      expect(find.text('添加时间 ↓'), findsNothing);
      expect(find.text('内容加载中…'), findsOneWidget);
      expect(find.text('正在加载图片…'), findsNothing);
      expect(api.findImagesCalls, 0);
      final chipsBefore = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .toList();
      expect(chipsBefore[0].selected, isTrue, reason: '视频应为选中态');
      expect(chipsBefore[1].selected, isFalse, reason: '图片应为未选中态');

      // 完整索引到达且视频数为 0：自动切到图片模式，默认添加时间降序。
      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _videoIndex(const []),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            api.findImagesCalls > 0 &&
            find.text('图片1').evaluate().isNotEmpty,
        reason: '纯图片目录完整索引后应加载图片',
      );
      await _pumpFrames(tester);
      expect(find.text('添加时间 ↓'), findsOneWidget);
      expect(find.text('文件名 ↑'), findsNothing);
      expect(find.text('内容加载中…'), findsNothing);
      expect(find.text('图片1'), findsOneWidget);
      expect(find.byType(StashImageCard), findsOneWidget);
      final chipsAfter = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .toList();
      expect(chipsAfter[0].selected, isFalse, reason: '视频应为未选中态');
      expect(chipsAfter[1].selected, isTrue, reason: '图片应为选中态');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '仅目录树阶段选择的排序在完整索引到达后保留',
    (tester) async {
      final api = _FakeApi();
      final controller = _MutableDirectory(
        DirectoryState(
          loading: true,
          complete: false,
          index: _treeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 3),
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
      await _pumpFrames(tester);
      expect(find.text('文件名 ↑'), findsOneWidget);

      await tester.tap(find.byTooltip('排序'));
      await _pumpFrames(tester);
      await tester.tap(find.text('添加时间'));
      await _pumpFrames(tester);
      expect(find.text('添加时间 ↓'), findsOneWidget);
      expect(find.text('文件名 ↑'), findsNothing);

      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await _pumpUntil(
        tester,
        () => api.sceneRequests == 1 && find.text('v1').evaluate().isNotEmpty,
        reason: '完整索引到达后应加载视频',
      );
      await _pumpFrames(tester);
      expect(find.text('添加时间 ↓'), findsOneWidget);
      expect(find.text('文件名 ↑'), findsNothing);
      expect(api.sceneRequestIds.single, ['v2', 'v1']);
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '仅目录树缺少根节点时根页面显示中性占位，完整索引到达后恢复目录',
    (tester) async {
      final api = _FakeApi();
      final controller = _MutableDirectory(
        DirectoryState(
          loading: true,
          complete: false,
          index: _treeIndex(folders: const []),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 3),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const {'/media': 3},
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('目录加载中…'), findsOneWidget);
      expect(find.textContaining('没有可显示的媒体目录'), findsNothing);
      expect(find.textContaining('此目录暂无已收录内容'), findsNothing);
      expect(find.textContaining('已移除'), findsNothing);
      expect(find.textContaining('暂无可显示内容'), findsNothing);

      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await _pumpFrames(tester, 30);
      expect(find.text('目录加载中…'), findsNothing);
      expect(find.textContaining('没有可显示的媒体目录'), findsNothing);
      expect(find.text('媒体根目录'), findsOneWidget);
      expect(find.text('/media'), findsWidgets);
      expect(find.text('视频 3 · 图片 3（含子目录）'), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '仅目录树缺少目标节点时目录页显示中性占位，完整索引到达后显示内容',
    (tester) async {
      final api = _FakeApi();
      final controller = _MutableDirectory(
        DirectoryState(
          loading: true,
          complete: false,
          index: _treeIndex(folders: const []),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 3),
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
      await _pumpFrames(tester);
      expect(find.text('目录加载中…'), findsOneWidget);
      expect(find.textContaining('此目录暂无已收录内容'), findsNothing);
      expect(find.textContaining('已移除'), findsNothing);
      expect(find.textContaining('内容加载中…'), findsNothing);

      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: _completeIndex(),
        ),
      );
      await _pumpUntil(
        tester,
        () => api.sceneRequests == 1 && find.text('v1').evaluate().isNotEmpty,
        reason: '完整索引到达后应显示视频',
      );
      await _pumpFrames(tester);
      expect(find.text('目录加载中…'), findsNothing);
      expect(find.textContaining('此目录暂无已收录内容'), findsNothing);
      expect(find.text('2 部视频（本层）'), findsOneWidget);
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '失败状态不显示加载中：根页面显示暂无可显示内容与重试，目录页显示内容暂不可用与重试',
    (tester) async {
      final root = _MutableDirectory(
        const DirectoryState(
          loading: false,
          complete: false,
          error: 'offline',
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            directoryProvider.overrideWith(() => root),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('暂无可显示内容'), findsOneWidget);
      expect(find.text('offline · 重试刷新'), findsOneWidget);
      expect(find.text('目录加载中…'), findsNothing);
      final rootRetry = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'offline · 重试刷新'),
      );
      expect(rootRetry.onPressed, isNotNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final directory = _MutableDirectory(
        DirectoryState(
          loading: false,
          complete: false,
          error: 'offline',
          index: _treeIndex(),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            directoryProvider.overrideWith(() => directory),
            scanProvider.overrideWith(_IdleScan.new),
            favoritesProvider.overrideWith(_EmptyFavorites.new),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(path: '/media'),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('内容暂不可用'), findsOneWidget);
      expect(find.text('offline · 重试刷新'), findsOneWidget);
      expect(find.text('内容加载中…'), findsNothing);
      expect(find.text('目录加载中…'), findsNothing);
      final directoryRetry = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'offline · 重试刷新'),
      );
      expect(directoryRetry.onPressed, isNotNull);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
