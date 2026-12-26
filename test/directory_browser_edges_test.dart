import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_image_viewer.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  int submissions = 0;
  final scanPaths = <String?>[];
  int jobQueueCalls = 0;
  final sceneRequests = <List<String>>[];
  final images = <StashImage>[];
  final imagePageCalls = <int>[];
  final pageGates = <int, Completer<void>>{};
  final nextPageGates = <int, List<Completer<void>>>{};
  final failPageOnce = <int, int>{};
  Completer<void>? findImagesGate;

  @override
  Future<ScanConfiguration> scanConfiguration() async =>
      const ScanConfiguration(roots: ['/media'], generateCovers: false);

  @override
  Future<List<ScanJob>> jobQueue() async {
    jobQueueCalls++;
    return const [];
  }

  @override
  Future<ScanJob?> findJob(String id) async =>
      ScanJob(id: id, status: 'FINISHED', description: 'Scanning');

  @override
  Future<String> scan({String? path, bool generatePreviews = false}) async {
    submissions++;
    scanPaths.add(path);
    return 'submitted';
  }

  @override
  Future<({List<DirectoryVideo> videos, int total})> directoryPage(
    int page,
  ) async => (videos: const <DirectoryVideo>[], total: 0);

  @override
  Future<({List<ServerFolder> folders, int total})> folderPage(
    int page,
  ) async => (folders: const [ServerFolder(id: '1', path: '/media')], total: 1);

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
    imagePageCalls.add(page);
    if (findImagesGate != null) await findImagesGate!.future;
    final gate = pageGates[page];
    if (gate != null) await gate.future;
    final queued = nextPageGates[page];
    if (queued != null && queued.isNotEmpty) {
      await queued.removeAt(0).future;
    }
    final remaining = failPageOnce[page] ?? 0;
    if (remaining > 0) {
      failPageOnce[page] = remaining - 1;
      throw const StashApiException('临时分页失败');
    }
    final start = (page - 1) * perPage;
    final items = start >= images.length
        ? const <StashImage>[]
        : images.skip(start).take(perPage).toList();
    return ImagePage(items: items, total: images.length);
  }

  @override
  Future<List<StashImage>> imagesByIds(List<String> ids) async {
    final byId = {for (final image in images) image.id: image};
    return ids.map((id) => byId[id]).whereType<StashImage>().toList();
  }

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    sceneRequests.add(List.of(ids));
    return ids.map(_video).toList();
  }
}

Scene _video(String id) {
  final number = int.parse(id.substring(1));
  final name = '第$number集';
  return Scene.fromJson({
    'id': id,
    'title': '',
    'files': [
      {
        'basename': '$name.mp4',
        'path': '/media/$name.mp4',
        'duration': 60,
        'width': 1920,
        'height': 1080,
      },
    ],
    'paths': <String, dynamic>{},
  });
}

StashImage _image(int number) => StashImage(
  id: 'i$number',
  title: '第$number张',
  thumbnailUrl: '',
  imageUrl: '',
  width: 640,
  height: 480,
  filePaths: ['/media/第$number张.jpg'],
);

class _FixedDirectory extends DirectoryController {
  _FixedDirectory(this.index);
  final DirectoryIndex index;

  @override
  DirectoryState build() => DirectoryState(loading: false, index: index);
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

final _indexStateProvider = StateProvider<DirectoryIndex?>((ref) => null);

class _WatchingDirectory extends DirectoryController {
  @override
  DirectoryState build() {
    final index = ref.watch(_indexStateProvider);
    return DirectoryState(loading: index == null, index: index);
  }
}

class _EmptyImages extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

class _ImmediateLibrary extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    items: [],
    total: 0,
    page: 1,
    isLoadingMore: false,
    sort: 'created_at',
    direction: 'DESC',
  );

  @override
  Future<void> refresh() async {}
}

ServerSession _session([String id = 'a']) => ServerSession(
  server: SavedServer(
    id: id,
    name: id,
    baseUrl: 'http://$id.test',
    version: '0.31.1',
    sceneCount: 0,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

DirectoryIndex _mediaIndex() => DirectoryIndex(
  videos: const {},
  scanRoots: const ['/media'],
  updatedAt: DateTime.utc(2026),
  folders: const [ServerFolder(id: '1', path: '/media')],
);

DirectoryIndex _archiveIndex() => DirectoryIndex(
  videos: const {},
  scanRoots: const ['/media'],
  updatedAt: DateTime.utc(2026),
  folders: const [
    ServerFolder(id: '1', path: '/media'),
    ServerFolder(id: '2', path: '/media/book.zip', archive: true),
    ServerFolder(id: '3', path: '/media/book.zip/inner'),
  ],
);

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

Future<void> _pumpImageRefresh(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _pumpFrames(WidgetTester tester, [int frames = 50]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _mountViewer(
  WidgetTester tester,
  ProviderContainer container,
  DirectoryImageQuery query,
  String initialId,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: DirectoryImageViewer(query: query, initialId: initialId),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  testWidgets('仅祖先标为压缩包时虚拟子目录禁用扫描，控制器提交前再次拒绝且不请求提交', (tester) async {
    final api = _FakeApi();
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => _FixedDirectory(_archiveIndex())),
        libraryProvider.overrideWith(_ImmediateLibrary.new),
        directoryImageCountProvider.overrideWith((ref, arg) async => 0),
        folderImageCountsProvider.overrideWith(
          (ref, arg) async => const <String, int>{},
        ),
        directoryImagesProvider.overrideWith(_EmptyImages.new),
        recentScenesProvider.overrideWith(
          (ref) async => const ScenePage(items: [], total: 0),
        ),
        recommendedScenesProvider.overrideWith(
          (ref) async => const ScenePage(items: [], total: 0),
        ),
        continueWatchingProvider.overrideWith(
          (ref) async => const <Scene>[],
        ),
        featuredSceneProvider.overrideWith((ref) async => null),
        tagsProvider.overrideWith((ref) async => const []),
        favoriteScenesProvider.overrideWith(_EmptyFavoriteScenes.new),
        favoritesProvider.overrideWith(_EmptyFavorites.new),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(scanProvider, (_, _) {});
    addTearDown(sub.close);

    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          !container.read(scanProvider).busy &&
          !container.read(scanProvider).checking &&
          api.jobQueueCalls >= 1,
      reason: '初始恢复检查应完成',
    );

    const inner = '/media/book.zip/inner';
    final index = container.read(directoryProvider).index!;
    expect(index.directory('/media/book.zip')!.archive, isTrue);
    expect(index.directory(inner)!.archive, isFalse);
    expect(index.isArchivePath(inner), isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DirectoryScreen(path: inner)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pump(const Duration(milliseconds: 500));
    final item = tester.widget<PopupMenuItem<String>>(
      find.widgetWithText(PopupMenuItem<String>, '扫描此目录'),
    );
    expect(item.enabled, isFalse);
    Navigator.of(tester.element(find.byType(DirectoryScreen))).pop();
    await tester.pump(const Duration(milliseconds: 500));

    final queueBefore = api.jobQueueCalls;
    await container.read(scanProvider.notifier).start(path: inner);
    final rejected = container.read(scanProvider);
    expect(rejected.error, '压缩图库内目录不支持扫描，请返回上级目录。');
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);
    expect(api.jobQueueCalls, queueBefore);

    // 普通目录仍可正常提交，确认仅虚拟子树被单独拦截。
    const normal = '/media';
    await container.read(scanProvider.notifier).start(path: normal);
    expect(api.submissions, 1);
    expect(api.scanPaths, [normal]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('查看第 45 张图片后刷新，首批仅 30 张时按当前 ID 恢复且页码一致', (tester) async {
    final api = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(
          () => _FixedDirectory(
            DirectoryIndex(
              videos: const {},
              scanRoots: const ['/media'],
              updatedAt: DateTime.utc(2026),
              folders: const [ServerFolder(id: '1', path: '/media')],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    final loaded = container.read(directoryImagesProvider(query)).requireValue;
    expect(loaded.items.length, 45);
    expect(loaded.offset, 45);
    final pageCallsBefore = api.imagePageCalls.length;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: DirectoryImageViewer(query: query, initialId: 'i45'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('第45张'), findsOneWidget);
    expect(find.text('45 / 45'), findsOneWidget);
    expect(find.byKey(const ValueKey('i45')), findsOneWidget);

    // 刷新后重新从首批 30 张开始。
    container.invalidate(directoryImagesProvider(query));
    await _pumpImageRefresh(tester);

    expect(api.imagePageCalls.length, greaterThan(pageCallsBefore));
    expect(api.imagePageCalls.last, 2);
    final refreshed = container
        .read(directoryImagesProvider(query))
        .requireValue;
    expect(refreshed.items.length, 45);
    expect(find.text('第45张'), findsOneWidget);
    expect(find.text('45 / 45'), findsOneWidget);
    expect(find.byKey(const ValueKey('i45')), findsOneWidget);

    // 恢复完成后立即向右滑动到上一张，onPageChanged 不应被跳页标记吞掉。
    await tester.drag(find.byType(PageView), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('第44张'), findsOneWidget);
    expect(find.text('44 / 45'), findsOneWidget);
    expect(find.byKey(const ValueKey('i44')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('刷新的图片已移除时回到可用位置并保持标题页码一致', (tester) async {
    final api = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(
          () => _FixedDirectory(
            DirectoryIndex(
              videos: const {},
              scanRoots: const ['/media'],
              updatedAt: DateTime.utc(2026),
              folders: const [ServerFolder(id: '1', path: '/media')],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    expect(
      container.read(directoryImagesProvider(query)).requireValue.items.length,
      45,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: DirectoryImageViewer(query: query, initialId: 'i45'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('45 / 45'), findsOneWidget);

    // 第 45 张消失，服务器只剩 44 张。
    api.images.removeLast();
    final removalCallsBefore = api.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpImageRefresh(tester);

    expect(tester.takeException(), isNull);
    final state = container.read(directoryImagesProvider(query)).requireValue;
    expect(state.items.length, 44);
    expect(state.total, 44);
    expect(find.text('第45张'), findsNothing);

    final pageText = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .firstWhere((text) => RegExp(r'^\d+ / 44$').hasMatch(text));
    final page = int.parse(pageText.split(' / ').first);
    expect(page, inInclusiveRange(1, 44));
    expect(find.text('第$page张'), findsOneWidget);
    final visible = tester
        .widgetList<InteractiveViewer>(find.byType(InteractiveViewer))
        .map((viewer) => viewer.key)
        .toList();
    expect(
      find.byKey(ValueKey('i$page')),
      findsOneWidget,
      reason: '页码、标题与图片必须一致；当前显示的图片：$visible',
    );
    // 目标确认消失后只回退一次，不重复发起恢复请求。
    expect(
      api.imagePageCalls.skip(removalCallsBefore).toList(),
      [1, 2],
      reason: '刷新首批 + 一次恢复加载后应确认目标已移除',
    );
    final callsAfterSettle = api.imagePageCalls.length;
    await _pumpFrames(tester, 40);
    expect(api.imagePageCalls.length, callsAfterSettle, reason: '不应出现恢复循环');
    expect(find.text('第$page张'), findsOneWidget);
    expect(find.text('$page / 44'), findsOneWidget);
    expect(find.byKey(ValueKey('i$page')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 回退稳定后立即执行一次向前的滑动，标题、页码与图片仍同步。
    final adjacent = page > 1 ? page - 1 : page + 1;
    await tester.drag(find.byType(PageView), Offset(page > 1 ? 600 : -600, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('第$adjacent张'), findsOneWidget);
    expect(find.text('$adjacent / 44'), findsOneWidget);
    expect(find.byKey(ValueKey('i$adjacent')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('超过 5 批的大图恢复会继续多轮加载直到目标出现', (tester) async {
    final api = _FakeApi()
      ..images.addAll(List.generate(2001, (i) => _image(i + 1)));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    for (var i = 0; i < 19; i++) {
      await container.read(directoryImagesProvider(query).notifier).loadMore();
    }
    final loaded = container.read(directoryImagesProvider(query)).requireValue;
    expect(loaded.items.length, 600);
    expect(loaded.items[500].id, 'i501');

    await _mountViewer(tester, container, query, 'i501');
    expect(find.text('第501张'), findsOneWidget);
    expect(find.text('501 / 2001'), findsOneWidget);
    expect(find.byKey(const ValueKey('i501')), findsOneWidget);

    // 刷新后重新从首批 30 张开始，恢复需要跨过 5 次尝试上限继续加载到第 17 页。
    final callsBefore = api.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () {
        final items = container
            .read(directoryImagesProvider(query))
            .asData
            ?.value
            .items;
        return items != null &&
            items.length >= 510 &&
            items.any((item) => item.id == 'i501');
      },
      reason: '恢复多轮后应加载到第 501 张所在页',
      attempts: 600,
    );
    await _pumpFrames(tester, 40);

    final refreshCalls = api.imagePageCalls.skip(callsBefore).toList();
    expect(refreshCalls.first, 1);
    expect(refreshCalls.last, 17, reason: '第 501 张位于第 17 页（每页 30 张）');
    expect(refreshCalls, [for (var p = 1; p <= 17; p++) p]);
    expect(refreshCalls.length, greaterThan(5));
    expect(tester.takeException(), isNull);
    // 恢复完成后，标题、页码与当前页图片必须一致可见。
    expect(find.text('501 / 2001'), findsOneWidget);
    expect(find.text('第501张'), findsOneWidget);
    expect(find.byKey(const ValueKey('i501')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('恢复加载挂起期间切服显示已切换提示且不继续后续页恢复', (tester) async {
    final apiA = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final apiB = _FakeApi();
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith((ref) {
          final current = ref.watch(session);
          return current?.id == 'b' ? apiB : apiA;
        }),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _mountViewer(tester, container, query, 'i45');
    expect(find.text('45 / 45'), findsOneWidget);
    sub.close();

    final gate = Completer<void>();
    apiA.pageGates[2] = gate;
    final callsBefore = apiA.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () => apiA.imagePageCalls.length >= callsBefore + 2,
      reason: '刷新后恢复加载应请求第 2 页并挂起',
    );

    // 恢复循环等待 loadMore 返回期间切换服务器。
    container.read(session.notifier).state = _session('b');
    await _pumpUntil(
      tester,
      () => find.text('服务器已切换，请返回后重新打开图片。').evaluate().isNotEmpty,
      reason: '切服后应显示已切换提示',
    );
    expect(find.byKey(const ValueKey('i45')), findsNothing);
    final oldCalls = List.of(apiA.imagePageCalls);
    // 切服导致图片列表重建时允许新会话加载自己的首批，但恢复循环不得继续向后翻页。
    expect(
      apiB.imagePageCalls.where((page) => page > 1),
      isEmpty,
      reason: '恢复循环不应在新服务器上继续加载后续页',
    );
    final newCalls = List.of(apiB.imagePageCalls);

    gate.complete();
    await _pumpFrames(tester, 30);
    expect(tester.takeException(), isNull);
    expect(find.text('服务器已切换，请返回后重新打开图片。'), findsOneWidget);
    expect(find.byKey(const ValueKey('i45')), findsNothing);
    expect(apiA.imagePageCalls, oldCalls, reason: '切服后旧会话不应再发起恢复分页');
    expect(apiB.imagePageCalls, newCalls, reason: '恢复循环不应在新服务器上继续加载');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('恢复加载挂起期间图片列表 provider 重建后仍能恢复目标', (tester) async {
    final api = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _mountViewer(tester, container, query, 'i45');
    expect(find.text('45 / 45'), findsOneWidget);

    final gate = Completer<void>();
    api.pageGates[2] = gate;
    final callsBefore = api.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () => api.imagePageCalls.length >= callsBefore + 2,
      reason: '刷新后恢复加载应请求第 2 页并挂起',
    );
    // 恢复循环等待期间由外部再次失效 provider（例如目录快照刷新）。
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () => api.imagePageCalls.length >= callsBefore + 3,
      reason: 'provider 应重新从首批开始加载',
    );

    api.pageGates.remove(2);
    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          find.text('第45张').evaluate().isNotEmpty &&
          find.text('45 / 45').evaluate().isNotEmpty &&
          find.byKey(const ValueKey('i45')).evaluate().isNotEmpty,
      reason: 'provider 重建后仍应恢复到目标图片',
      attempts: 600,
    );
    expect(tester.takeException(), isNull);
    final restored = container
        .read(directoryImagesProvider(query))
        .requireValue;
    expect(restored.items.length, 45);
    expect(find.text('第45张'), findsOneWidget);
    expect(find.text('45 / 45'), findsOneWidget);
    expect(find.byKey(const ValueKey('i45')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('恢复挂起期间切到 B 再切回 A，仍能重新恢复到目标且不循环', (tester) async {
    final apiA = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final apiB = _FakeApi();
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith((ref) {
          final current = ref.watch(session);
          return current?.id == 'b' ? apiB : apiA;
        }),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _mountViewer(tester, container, query, 'i45');
    expect(find.text('45 / 45'), findsOneWidget);

    final gate = Completer<void>();
    apiA.pageGates[2] = gate;
    final callsBefore = apiA.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () => apiA.imagePageCalls.length >= callsBefore + 2,
      reason: '刷新后恢复加载应请求第 2 页并挂起',
    );

    // 挂起期间切到 B，再切回 A。
    container.read(session.notifier).state = _session('b');
    await _pumpUntil(
      tester,
      () => find.text('服务器已切换，请返回后重新打开图片。').evaluate().isNotEmpty,
      reason: '切到 B 后应显示已切换提示',
    );
    final callsBeforeBack = apiA.imagePageCalls.length;
    container.read(session.notifier).state = _session('a');
    await _pumpUntil(
      tester,
      () => apiA.imagePageCalls.length > callsBeforeBack,
      reason: '切回 A 后应重新从首批加载图片列表',
    );
    expect(tester.takeException(), isNull);

    // 放行旧请求的 gate，等待新的恢复轮次把目标所在页加载完并稳定。
    apiA.pageGates.remove(2);
    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          find.text('第45张').evaluate().isNotEmpty &&
          find.text('45 / 45').evaluate().isNotEmpty &&
          find.byKey(const ValueKey('i45')).evaluate().isNotEmpty,
      reason: '切回 A 后应重新恢复到目标图片',
      attempts: 600,
    );
    expect(tester.takeException(), isNull);

    // 恢复完成后按真实帧间隔继续推进，不应无限分页；稳定后仍应是目标图。
    final settledCalls = List.of(apiA.imagePageCalls);
    await tester.pumpAndSettle();
    expect(apiA.imagePageCalls, settledCalls, reason: '切回 A 后不应出现恢复循环');
    expect(tester.takeException(), isNull);
    expect(
      find.text('第45张'),
      findsOneWidget,
      reason:
          '恢复完成后应停在目标图片，实际：'
          '${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
    );
    expect(find.text('45 / 45'), findsOneWidget);
    expect(find.byKey(const ValueKey('i45')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('旧恢复回调完成不会清掉切回 A 后新恢复轮次的进行状态', (tester) async {
    final apiA = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final apiB = _FakeApi();
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith((ref) {
          final current = ref.watch(session);
          return current?.id == 'b' ? apiB : apiA;
        }),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _mountViewer(tester, container, query, 'i31');
    expect(find.text('31 / 45'), findsOneWidget);

    // 第 1 轮恢复停在旧 A 会话的第 2 页请求上。
    final oldGate = Completer<void>();
    final newGate = Completer<void>();
    apiA.nextPageGates[2] = [oldGate, newGate];
    final callsBefore = apiA.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () => apiA.imagePageCalls.length >= callsBefore + 2,
      reason: '刷新后第一轮恢复应请求第 2 页并挂起',
    );

    // 切到 B 再切回 A；切回后 provider 重建会启动新恢复轮次并挂起在 newGate。
    container.read(session.notifier).state = _session('b');
    await _pumpUntil(
      tester,
      () => find.text('服务器已切换，请返回后重新打开图片。').evaluate().isNotEmpty,
      reason: '切到 B 后应显示已切换提示',
    );
    container.read(session.notifier).state = _session('a');
    await _pumpUntil(
      tester,
      () => apiA.imagePageCalls.length >= callsBefore + 4,
      reason: '切回 A 后新恢复轮次应再次请求第 2 页并挂起',
    );
    await tester.pump();
    expect(apiA.imagePageCalls.last, 2);

    TextButton prevButton() =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, '上一张'));
    TextButton nextButton() =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, '下一张'));
    expect(prevButton().onPressed, isNull, reason: '新恢复轮次进行中上一张应禁用');
    expect(nextButton().onPressed, isNull, reason: '新恢复轮次进行中下一张应禁用');

    // 放行旧 A 回调：它不属于当前轮次，不能清除新轮次的 _restoring。
    oldGate.complete();
    await _pumpFrames(tester, 20);
    final callsAfterOld = apiA.imagePageCalls.length;
    await _pumpFrames(tester, 20);
    expect(apiA.imagePageCalls.length, callsAfterOld, reason: '旧回调完成不应重启恢复循环');
    expect(prevButton().onPressed, isNull, reason: '旧回调不应提前启用上一张');
    expect(nextButton().onPressed, isNull, reason: '旧回调不应提前启用下一张');
    expect(find.text('第31张'), findsNothing, reason: '新恢复轮次尚未完成时不应显示目标');

    // 放行新轮次的请求后恢复到目标图片，按钮恢复可用。
    newGate.complete();
    await _pumpUntil(
      tester,
      () =>
          find.text('第31张').evaluate().isNotEmpty &&
          find.text('31 / 45').evaluate().isNotEmpty &&
          find.byKey(const ValueKey('i31')).evaluate().isNotEmpty,
      reason: '新恢复轮次应在放行后恢复到目标图片',
      attempts: 600,
    );
    final settledCalls = List.of(apiA.imagePageCalls);
    await tester.pumpAndSettle();
    expect(apiA.imagePageCalls, settledCalls, reason: '恢复完成后不应继续分页');
    expect(prevButton().onPressed, isNotNull);
    expect(nextButton().onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('恢复加载临时失败保留目标 ID，用户重试成功后仍能回到目标图片', (tester) async {
    final api = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _mountViewer(tester, container, query, 'i45');
    expect(find.text('45 / 45'), findsOneWidget);

    // 恢复轮次请求第 2 页时临时失败一次。
    api.failPageOnce[2] = 1;
    final callsBefore = api.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(tester, () {
      final state = container
          .read(directoryImagesProvider(query))
          .asData
          ?.value;
      return state != null &&
          state.error != null &&
          api.imagePageCalls.length >= callsBefore + 2;
    }, reason: '刷新后恢复加载第 2 页应临时失败并停留在错误状态');
    await _pumpFrames(tester, 20);
    final failed = container.read(directoryImagesProvider(query)).requireValue;
    expect(failed.items.length, 30);
    expect(failed.error, isNotNull);
    expect(failed.hasMore, true);
    expect(
      api.imagePageCalls.skip(callsBefore).toList(),
      [1, 2],
      reason: '临时失败后不应自动反复重试，也不应继续请求第 3 页',
    );
    // 临时失败期间显示回退项，但不应把目标 ID 覆盖为回退项。
    expect(find.text('第45张'), findsNothing);
    expect(find.text('第30张'), findsOneWidget);

    // 用户点击下一页重试（等价于调用 loadMore），本次成功后目标应恢复。
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _pumpUntil(
      tester,
      () =>
          find.text('第45张').evaluate().isNotEmpty &&
          find.text('45 / 45').evaluate().isNotEmpty &&
          find.byKey(const ValueKey('i45')).evaluate().isNotEmpty,
      reason: '重试成功后应恢复到原目标图片',
      attempts: 600,
    );
    expect(tester.takeException(), isNull);
    final callsAfterRetry = api.imagePageCalls.length;
    await _pumpFrames(tester, 20);
    expect(api.imagePageCalls.length, callsAfterRetry);
    expect(find.text('第45张'), findsOneWidget);
    expect(find.text('45 / 45'), findsOneWidget);
    expect(find.byKey(const ValueKey('i45')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('恢复请求挂起期间上一张下一张禁用，恢复完成后恢复可用', (tester) async {
    final api = _FakeApi()
      ..images.addAll(List.generate(45, (i) => _image(i + 1)));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => _FixedDirectory(_mediaIndex())),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await container.read(directoryImagesProvider(query).future);
    await container.read(directoryImagesProvider(query).notifier).loadMore();
    await _mountViewer(tester, container, query, 'i31');
    expect(find.text('第31张'), findsOneWidget);
    expect(find.text('31 / 45'), findsOneWidget);

    final gate = Completer<void>();
    api.pageGates[2] = gate;
    final callsBefore = api.imagePageCalls.length;
    container.invalidate(directoryImagesProvider(query));
    await _pumpUntil(
      tester,
      () => api.imagePageCalls.length >= callsBefore + 2,
      reason: '刷新后恢复加载应请求第 2 页并挂起',
    );
    await tester.pump();

    TextButton prevButton() =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, '上一张'));
    TextButton nextButton() =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, '下一张'));
    expect(prevButton().onPressed, isNull, reason: '恢复期间上一张应禁用');
    expect(nextButton().onPressed, isNull, reason: '恢复期间下一张应禁用');

    final callsWhilePaused = api.imagePageCalls.length;
    await tester.tap(find.widgetWithText(TextButton, '下一张'));
    await tester.tap(find.widgetWithText(TextButton, '上一张'));
    await _pumpFrames(tester, 10);
    expect(api.imagePageCalls.length, callsWhilePaused, reason: '禁用按钮不应触发加载');
    expect(find.text('31 / 45'), findsNothing, reason: '挂起时目标尚未恢复');

    api.pageGates.remove(2);
    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          find.text('第31张').evaluate().isNotEmpty &&
          find.text('31 / 45').evaluate().isNotEmpty &&
          find.byKey(const ValueKey('i31')).evaluate().isNotEmpty,
      reason: '放行后应恢复到目标图片',
      attempts: 600,
    );
    expect(tester.takeException(), isNull);
    expect(prevButton().onPressed, isNotNull, reason: '恢复完成后上一张应可用');
    expect(nextButton().onPressed, isNotNull, reason: '恢复完成后下一张应可用');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('图片查看器在 complete 从 true 变 false 时显示加载中而非已无图片，恢复后继续显示图片', (
    tester,
  ) async {
    final api = _FakeApi()..images.add(_image(1));
    final controller = _MutableDirectory(
      DirectoryState(loading: false, complete: true, index: _mediaIndex()),
    );
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => controller),
      ],
    );
    addTearDown(container.dispose);
    const query = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);
    await container.read(directoryImagesProvider(query).future);

    await _mountViewer(tester, container, query, 'i1');
    expect(find.text('第1张'), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.text('此范围已没有图片，请返回刷新。'), findsNothing);

    // complete 变为 false：不得显示“此范围已没有图片”，应显示加载中。
    controller.update(
      DirectoryState(loading: true, complete: false, index: _mediaIndex()),
    );
    await _pumpUntil(
      tester,
      () => find.text('图片列表加载中…').evaluate().isNotEmpty,
      reason: 'complete 为 false 时应显示图片列表加载中',
    );
    await _pumpFrames(tester, 20);
    expect(find.text('此范围已没有图片，请返回刷新。'), findsNothing);
    expect(find.text('图片列表加载中…'), findsOneWidget);
    expect(find.text('第1张'), findsNothing);
    expect(tester.takeException(), isNull);

    // 恢复 complete 为 true 后重新加载并显示图片。
    controller.update(
      DirectoryState(loading: false, complete: true, index: _mediaIndex()),
    );
    await _pumpUntil(
      tester,
      () =>
          find.text('第1张').evaluate().isNotEmpty &&
          find.text('1 / 1').evaluate().isNotEmpty &&
          find.byKey(const ValueKey('i1')).evaluate().isNotEmpty,
      reason: 'complete 恢复后应重新显示图片',
    );
    await _pumpFrames(tester, 20);
    expect(find.text('图片列表加载中…'), findsNothing);
    expect(find.text('此范围已没有图片，请返回刷新。'), findsNothing);
    expect(find.text('第1张'), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('同目录定位第 100 部视频，后台替换同顺序快照后仍在窗口内', (tester) async {
    final api = _FakeApi();
    List<DirectoryVideo> videos() => [
      for (var i = 1; i <= 120; i++)
        DirectoryVideo(
          id: 'v${i.toString().padLeft(3, '0')}',
          createdAt: '',
          paths: ['/media/第$i集.mp4'],
        ),
    ];
    DirectoryIndex snapshot(List<DirectoryVideo> rows) => DirectoryIndex(
      videos: {for (final row in rows) row.id: row},
      scanRoots: const ['/media'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '1', path: '/media')],
    );
    final initialRows = videos();
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        _indexStateProvider.overrideWith((ref) => snapshot(initialRows)),
        directoryProvider.overrideWith(_WatchingDirectory.new),
        directoryImageCountProvider.overrideWith((ref, arg) async => 0),
        folderImageCountsProvider.overrideWith(
          (ref, arg) async => const <String, int>{},
        ),
        directoryImagesProvider.overrideWith(_EmptyImages.new),
        favoritesProvider.overrideWith(() => _EmptyFavorites()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: DirectoryScreen(path: '/media', sceneId: 'v100'),
        ),
      ),
    );
    await _pumpUntil(
      tester,
      () => api.sceneRequests.isNotEmpty,
      reason: '应请求已定位窗口的视频详情',
    );
    await tester.pump(const Duration(milliseconds: 50));

    final firstRequest = api.sceneRequests.first;
    expect(firstRequest, contains('v100'));
    expect(firstRequest, isNot(contains('v001')));
    expect(firstRequest.first, 'v100');
    expect(find.text('当前视频'), findsOneWidget);
    expect(find.text('第100集'), findsOneWidget);
    expect(find.text('120 部视频（本层）'), findsOneWidget);
    expect(find.text('已定位当前视频，可加载前面的影片'), findsOneWidget);
    expect(api.sceneRequests.length, 1);

    // 后台以同顺序的新快照替换索引，触发重建。
    final replaced = snapshot(videos());
    container.read(_indexStateProvider.notifier).state = replaced;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(api.sceneRequests.length, 1, reason: '窗口内容未变时不应重新加载前 30 部');
    expect(find.text('当前视频'), findsOneWidget);
    expect(find.text('第100集'), findsOneWidget);
    expect(find.text('已定位当前视频，可加载前面的影片'), findsOneWidget);
    expect(find.text('第1集'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

class _EmptyFavorites extends FavoritesController {
  @override
  Future<Set<String>> build() async => const <String>{};
}

class _EmptyFavoriteScenes extends FavoriteScenesController {
  @override
  Future<FavoriteScenesState> build() async => const FavoriteScenesState();
}
