import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';

class _FakeApi extends StashApiClient {
  _FakeApi()
    : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  int configCalls = 0;
  int folderCalls = 0;
  int directoryCalls = 0;
  int imageCountsCalls = 0;
  int imageIndexPageCalls = 0;
  int findImagesCalls = 0;
  int imagesByIdsCalls = 0;
  final findImagesFilters = <Map<String, dynamic>?>[];

  List<String> roots = const ['/media'];
  List<ServerFolder> folders = const [ServerFolder(id: '1', path: '/media')];
  List<DirectoryVideo> videos = const [];
  List<StashImage> findImageItems = const [];
  int folderPageSize = 500;
  int directoryPageSize = 500;

  final configGates = <int, Completer<void>>{};
  final folderGates = <int, Completer<void>>{};
  final directoryGates = <int, Completer<void>>{};
  final failingConfigCalls = <int>{};
  final failingFolderCalls = <int>{};
  final failingDirectoryCalls = <int>{};

  @override
  Future<ScanConfiguration> scanConfiguration() async {
    final call = ++configCalls;
    final snapshot = List<String>.from(roots);
    final gate = configGates[call];
    if (gate != null) await gate.future;
    if (failingConfigCalls.contains(call)) {
      throw const StashApiException('offline');
    }
    return ScanConfiguration(roots: snapshot, generateCovers: false);
  }

  @override
  Future<({List<ServerFolder> folders, int total})> folderPage(int page) async {
    final call = ++folderCalls;
    final rows = List<ServerFolder>.from(folders);
    final size = folderPageSize;
    final gate = folderGates[call];
    if (gate != null) await gate.future;
    if (failingFolderCalls.contains(call)) {
      throw const StashApiException('offline');
    }
    final start = (page - 1) * size;
    return (
      folders: start >= rows.length
          ? const <ServerFolder>[]
          : rows.skip(start).take(size).toList(),
      total: rows.length,
    );
  }

  @override
  Future<({List<DirectoryVideo> videos, int total})> directoryPage(
    int page,
  ) async {
    final call = ++directoryCalls;
    final rows = List<DirectoryVideo>.from(videos);
    final size = directoryPageSize;
    final gate = directoryGates[call];
    if (gate != null) await gate.future;
    if (failingDirectoryCalls.contains(call)) {
      throw const StashApiException('offline');
    }
    final start = (page - 1) * size;
    return (
      videos: start >= rows.length
          ? const <DirectoryVideo>[]
          : rows.skip(start).take(size).toList(),
      total: rows.length,
    );
  }

  @override
  Future<Map<String, int>> imageCounts(
    Map<String, Map<String, dynamic>> scopes,
  ) async {
    imageCountsCalls++;
    return {
      for (final key in scopes.keys)
        key: key == '/media'
            ? 2
            : key == '/media/sub'
            ? 1
            : 2,
    };
  }

  @override
  Future<({List<DirectoryVideo> items, int total})> imageIndexPage(
    int page,
    Map<String, dynamic> imageFilter,
  ) async {
    imageIndexPageCalls++;
    return (
      items: [
        DirectoryVideo(id: 'img1', createdAt: '', paths: ['/media/pic.jpg']),
      ],
      total: 1,
    );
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
    return ImagePage(
      items: List<StashImage>.from(findImageItems),
      total: findImageItems.length,
    );
  }

  @override
  Future<List<StashImage>> imagesByIds(List<String> ids) async {
    imagesByIdsCalls++;
    return [
      for (final id in ids)
        StashImage(
          id: id,
          title: id,
          thumbnailUrl: '',
          imageUrl: '',
          width: 640,
          height: 480,
          filePaths: const ['/media/pic.jpg'],
        ),
    ];
  }

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async => const [];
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

DirectoryVideo _video(String id, String path) =>
    DirectoryVideo(id: id, createdAt: '2026-01-01T00:00:00Z', paths: [path]);

String _snapshotJson({
  required List<DirectoryVideo> videos,
  required List<ServerFolder> folders,
  List<String> roots = const ['/media'],
}) => jsonEncode({
  'videos': videos.map((v) => v.toJson()).toList(),
  'roots': roots,
  'updatedAt': DateTime.utc(2026, 1, 1).toIso8601String(),
  'folders': folders.map((f) => f.toJson()).toList(),
});

Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 400; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not met before timeout${reason == null ? '' : ': $reason'}');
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

DirectoryIndex _treeIndex({
  List<ServerFolder> folders = const [
    ServerFolder(id: '1', path: '/media'),
    ServerFolder(id: '2', path: '/media/sub'),
  ],
}) => DirectoryIndex(
  videos: const {},
  scanRoots: const ['/media'],
  updatedAt: DateTime.utc(2026, 1, 1),
  folders: folders,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeApi api;

  setUp(() {
    api = _FakeApi();
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  ProviderContainer containerFor({
    List<Override> extra = const [],
    StateProvider<ServerSession?>? session,
    StashApiClient Function(ServerSession? session)? apiFor,
  }) {
    return ProviderContainer(
      overrides: [
        if (session != null)
          activeServerSessionProvider.overrideWith(
            (ref) => ref.watch(session),
          )
        else
          activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith(
          (ref) => apiFor == null
              ? api
              : apiFor(
                  session != null
                      ? ref.watch(session)
                      : ref.watch(activeServerSessionProvider),
                ),
        ),
        ...extra,
      ],
    );
  }

  test(
    '无缓存首次拉取：目录树先行且不写缓存，视频分页完成后一次性保存完整快照',
    () async {
      api.folders = const [
        ServerFolder(id: '1', path: '/media'),
        ServerFolder(id: '2', path: '/media/sub'),
      ];
      api.videos = [
        _video('v1', '/media/a.mp4'),
        _video('v2', '/media/b.mp4'),
        _video('v3', '/media/sub/c.mp4'),
      ];
      api.directoryPageSize = 2;
      final page1 = Completer<void>();
      final page2 = Completer<void>();
      api.directoryGates[1] = page1;
      api.directoryGates[2] = page2;

      final container = containerFor();
      addTearDown(container.dispose);
      final sub = container.listen(directoryProvider, (_, _) {});
      addTearDown(sub.close);

      await _waitFor(
        () =>
            api.folderCalls == 1 &&
            api.directoryCalls == 1 &&
            container.read(directoryProvider).index != null,
        reason: 'folder tree should be published while videos are blocked',
      );

      var state = container.read(directoryProvider);
      expect(state.index, isNotNull);
      expect(state.complete, isFalse);
      expect(state.loading, isTrue);
      expect(state.index!.directory('/media'), isNotNull);
      expect(state.index!.directory('/media/sub'), isNotNull);
      expect(state.index!.roots, contains('/media'));
      expect(state.index!.videos, isEmpty);

      var prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys(),
        isEmpty,
        reason: 'partial tree must not be cached',
      );

      // Release page 1; page 2 is still blocked and no cache may be written yet.
      page1.complete();
      await _waitFor(() => api.directoryCalls == 2);
      await _settle();
      state = container.read(directoryProvider);
      expect(state.complete, isFalse);
      expect(state.loading, isTrue);
      expect(state.index!.videos, isEmpty);
      prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys(),
        isEmpty,
        reason: 'multi-page videos must not be cached before completion',
      );

      page2.complete();
      await _waitFor(
        () =>
            container.read(directoryProvider).complete &&
            !container.read(directoryProvider).loading,
        reason: 'complete snapshot should be published after all pages',
      );
      await _settle();

      state = container.read(directoryProvider);
      expect(state.complete, isTrue);
      expect(state.loading, isFalse);
      expect(state.index!.videos.keys, containsAll(['v1', 'v2', 'v3']));
      expect(state.index!.directory('/media/sub'), isNotNull);

      prefs = await SharedPreferences.getInstance();
      final keys = prefs
          .getKeys()
          .where((key) => key.startsWith('directory_index'))
          .toList();
      expect(keys, ['directory_index_v2_a']);
      final saved =
          jsonDecode(prefs.getString('directory_index_v2_a')!)
              as Map<String, dynamic>;
      expect((saved['videos'] as List).length, 3);
      expect((saved['folders'] as List).length, 2);
      expect(saved['roots'], ['/media']);
      expect(DateTime.tryParse(saved['updatedAt'] as String), isNotNull);
    },
  );

  test(
    '已有完整快照刷新：刷新期间保留原完整索引，完成后替换并保存，失败保留原快照',
    () async {
      final folders = const [
        ServerFolder(id: '1', path: '/media'),
        ServerFolder(id: '2', path: '/media/sub'),
      ];
      SharedPreferences.setMockInitialValues({
        'directory_index_v2_a': _snapshotJson(
          videos: [_video('old', '/media/old.mp4')],
          folders: folders,
        ),
      });
      api.folders = folders;
      api.videos = [_video('new', '/media/new.mp4')];

      final container = containerFor();
      addTearDown(container.dispose);
      final sub = container.listen(directoryProvider, (_, _) {});
      addTearDown(sub.close);

      await _waitFor(
        () =>
            api.configCalls == 1 &&
            container.read(directoryProvider).index != null &&
            !container.read(directoryProvider).loading,
      );
      // Restore round also fetched and replaced the seeded snapshot with api's.
      expect(container.read(directoryProvider).index!.videos.keys, ['new']);

      final gate = Completer<void>();
      api.folderGates[2] = gate;
      final refreshFuture = container.read(directoryProvider.notifier).refresh();
      await _waitFor(() => api.folderCalls == 2);
      await _settle();

      var state = container.read(directoryProvider);
      expect(state.index, isNotNull);
      expect(state.index!.videos.keys, ['new']);
      expect(state.complete, isTrue);
      expect(state.loading, isTrue);

      gate.complete();
      await refreshFuture;
      await _settle();
      state = container.read(directoryProvider);
      expect(state.loading, isFalse);
      expect(state.complete, isTrue);
      expect(state.index!.videos.keys, ['new']);
      expect(state.error, isNull);

      // Refresh failure keeps the previous complete snapshot and cache.
      api.videos = [_video('newer', '/media/newer.mp4')];
      api.failingConfigCalls.add(3);
      await container.read(directoryProvider.notifier).refresh();
      await _settle();
      state = container.read(directoryProvider);
      expect(state.complete, isTrue);
      expect(state.loading, isFalse);
      expect(state.error, isNotNull);
      expect(state.index!.videos.keys, ['new']);
      final prefs = await SharedPreferences.getInstance();
      final cached =
          jsonDecode(prefs.getString('directory_index_v2_a')!)
              as Map<String, dynamic>;
      expect(
        (cached['videos'] as List).map((row) => (row as Map)['id']),
        ['new'],
        reason: 'failed refresh must not overwrite the cache with partial data',
      );
    },
  );

  test('仅目录树阶段视频分页失败保留目录树且不写缓存，refresh 重试成功后写缓存', () async {
    api.folders = const [
      ServerFolder(id: '1', path: '/media'),
      ServerFolder(id: '2', path: '/media/sub'),
    ];
    api.videos = [_video('v1', '/media/a.mp4')];
    api.failingDirectoryCalls.add(1);

    final container = containerFor();
    addTearDown(container.dispose);
    final sub = container.listen(directoryProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          api.directoryCalls == 1 &&
          container.read(directoryProvider).error != null &&
          !container.read(directoryProvider).loading,
    );
    await _settle();

    var state = container.read(directoryProvider);
    expect(state.index, isNotNull);
    expect(state.index!.directory('/media/sub'), isNotNull);
    expect(state.complete, isFalse);
    expect(state.error, isNotNull);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((key) => key.startsWith('directory_index')),
      isEmpty,
    );

    api.failingDirectoryCalls.clear();
    await container.read(directoryProvider.notifier).refresh();
    await _waitFor(
      () =>
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
    );
    await _settle();

    state = container.read(directoryProvider);
    expect(state.complete, isTrue);
    expect(state.error, isNull);
    expect(state.index!.videos.keys, ['v1']);
    final saved = prefs.getString('directory_index_v2_a');
    expect(saved, isNotNull);
    expect(
      ((jsonDecode(saved!) as Map<String, dynamic>)['videos'] as List).length,
      1,
    );
  });

  test(
    '并发：refresh 复用进行中的拉取，refreshAfterScan 追加一轮并等待结果，失败保留旧快照',
    () async {
      final folders = const [ServerFolder(id: '1', path: '/media')];
      SharedPreferences.setMockInitialValues({
        'directory_index_v2_a': _snapshotJson(
          videos: [_video('old', '/media/old.mp4')],
          folders: folders,
        ),
      });
      api.folders = folders;
      api.videos = [_video('old', '/media/old.mp4')];

      final container = containerFor();
      addTearDown(container.dispose);
      final sub = container.listen(directoryProvider, (_, _) {});
      addTearDown(sub.close);

      await _waitFor(
        () =>
            api.configCalls == 1 &&
            !container.read(directoryProvider).loading &&
            container.read(directoryProvider).index != null,
      );
      await _settle();

      // Background fetch (round 2) blocked in the video page loop.
      final gate = Completer<void>();
      api.directoryGates[2] = gate;
      var bgDone = false;
      var refreshDone = false;
      final bg = container
          .read(directoryProvider.notifier)
          .refresh()
          .whenComplete(() => bgDone = true);
      await _waitFor(() => api.directoryCalls == 2);

      final repeated = container
          .read(directoryProvider.notifier)
          .refresh()
          .whenComplete(() => refreshDone = true);
      api.failingDirectoryCalls.add(3);
      final afterScan = container
          .read(directoryProvider.notifier)
          .refreshAfterScan();
      final afterScanAgain = container
          .read(directoryProvider.notifier)
          .refreshAfterScan();

      await _settle();
      expect(api.configCalls, 2, reason: 'refresh must reuse in-flight fetch');
      expect(api.folderCalls, 2);
      expect(api.directoryCalls, 2);
      expect(bgDone, isFalse);
      expect(refreshDone, isFalse);
      expect(afterScanAgain, same(afterScan));

      gate.complete();
      await Future.wait([bg, repeated, afterScan]);
      await _waitFor(
        () =>
            !container.read(directoryProvider).loading &&
            container.read(directoryProvider).error != null,
      );
      await _settle();

      expect(api.configCalls, 3, reason: 'one appended round after scan');
      expect(api.folderCalls, 3);
      expect(api.directoryCalls, 3);
      final state = container.read(directoryProvider);
      expect(state.error, isNotNull);
      expect(state.loading, isFalse);
      expect(state.complete, isTrue);
      expect(
        state.index!.videos.keys,
        ['old'],
        reason: 'appended round failure keeps previous complete snapshot',
      );
      final prefs = await SharedPreferences.getInstance();
      final cached =
          jsonDecode(prefs.getString('directory_index_v2_a')!)
              as Map<String, dynamic>;
      expect(
        (cached['videos'] as List).map((row) => (row as Map)['id']),
        ['old'],
      );
    },
  );

  test('切服后旧服务器迟到响应不覆盖新服务器状态与缓存', () async {
    final apiA = _FakeApi()
      ..folders = const [ServerFolder(id: '1', path: '/media')]
      ..videos = [_video('a1', '/media/a.mp4')];
    final apiB = _FakeApi()
      ..folders = const [ServerFolder(id: '9', path: '/media')]
      ..videos = [_video('b1', '/media/b.mp4')];
    final gate = Completer<void>();
    apiA.directoryGates[1] = gate;

    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = containerFor(
      session: session,
      apiFor: (current) => current?.id == 'b' ? apiB : apiA,
    );
    addTearDown(container.dispose);
    final sub = container.listen(directoryProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          apiA.configCalls == 1 &&
          apiA.folderCalls == 1 &&
          apiA.directoryCalls == 1,
    );

    container.read(session.notifier).state = _session('b');
    await _waitFor(
      () =>
          apiB.configCalls == 1 &&
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
      reason: 'server B should load independently',
    );
    await _settle();
    expect(container.read(directoryProvider).index!.videos.keys, ['b1']);

    gate.complete();
    await _settle();
    await _waitFor(() => apiA.directoryCalls == 1);
    await _settle();

    final state = container.read(directoryProvider);
    expect(state.complete, isTrue);
    expect(state.loading, isFalse);
    expect(state.index!.videos.keys, ['b1']);
    expect(state.index!.videos.keys, isNot(contains('a1')));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('directory_index_v2_a'), isNull);
    final cachedB =
        jsonDecode(prefs.getString('directory_index_v2_b')!)
            as Map<String, dynamic>;
    expect(
      (cachedB['videos'] as List).map((row) => (row as Map)['id']),
      ['b1'],
    );
  });

  test('directory_images 门控：仅目录树阶段不请求图片接口，complete 后才请求', () async {
    final controller = _MutableDirectory(
      DirectoryState(
        loading: true,
        complete: false,
        index: _treeIndex(),
      ),
    );
    final container = containerFor(
      extra: [directoryProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);
    const scope = (path: '/media', recursive: false);
    const query = (
      path: '/media',
      recursive: false,
      byDate: false,
      descending: false,
    );
    const dateQuery = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final countSub = container.listen(
      directoryImageCountProvider(scope),
      (_, _) {},
    );
    final folderCountSub = container.listen(
      folderImageCountsProvider('["/media"]'),
      (_, _) {},
    );
    final orderSub = container.listen(
      directoryImageOrderProvider(scope),
      (_, _) {},
    );
    final imagesSub = container.listen(
      directoryImagesProvider(query),
      (_, _) {},
    );
    final dateImagesSub = container.listen(
      directoryImagesProvider(dateQuery),
      (_, _) {},
    );
    addTearDown(countSub.close);
    addTearDown(folderCountSub.close);
    addTearDown(orderSub.close);
    addTearDown(imagesSub.close);
    addTearDown(dateImagesSub.close);

    await _settle();
    expect(await container.read(directoryImageCountProvider(scope).future), isNull);
    expect(
      await container.read(folderImageCountsProvider('["/media"]').future),
      isEmpty,
    );
    expect(await container.read(directoryImageOrderProvider(scope).future), isEmpty);
    expect(
      (await container.read(directoryImagesProvider(query).future)).items,
      isEmpty,
    );
    expect(
      (await container.read(directoryImagesProvider(dateQuery).future)).items,
      isEmpty,
    );
    await _settle();
    expect(api.imageCountsCalls, 0);
    expect(api.imageIndexPageCalls, 0);
    expect(api.findImagesCalls, 0);
    expect(api.imagesByIdsCalls, 0);

    controller.update(
      DirectoryState(
        loading: false,
        complete: true,
        index: DirectoryIndex(
          videos: {
            'v1': _video('v1', '/media/a.mp4'),
          },
          scanRoots: const ['/media'],
          updatedAt: DateTime.utc(2026, 1, 1),
          folders: const [ServerFolder(id: '1', path: '/media')],
        ),
      ),
    );
    await _settle();
    await _waitFor(
      () =>
          api.imageCountsCalls > 0 &&
          api.imageIndexPageCalls > 0 &&
          api.findImagesCalls > 0 &&
          api.imagesByIdsCalls > 0,
      reason: 'complete index should unlock image requests',
    );
    expect(await container.read(directoryImageCountProvider(scope).future), 2);
    expect(
      await container.read(folderImageCountsProvider('["/media"]').future),
      {'/media': 2},
    );
    expect(
      await container.read(directoryImageOrderProvider(scope).future),
      ['img1'],
    );
    expect(
      (await container.read(directoryImagesProvider(query).future)).total,
      1,
    );
  });

  test('预热：首页请求完成前不创建目录 provider，完成后自动拉取且仅一次', () async {
    final recent = Completer<ScenePage>();
    final container = containerFor(
      extra: [recentScenesProvider.overrideWith((ref) => recent.future)],
    );
    addTearDown(container.dispose);
    final sub = container.listen(directoryWarmupProvider, (_, _) {});
    addTearDown(sub.close);

    await _settle();
    expect(container.exists(directoryProvider), isFalse);
    expect(api.configCalls, 0);
    expect(api.folderCalls, 0);

    recent.complete(const ScenePage(items: [], total: 0));
    await _waitFor(
      () =>
          api.configCalls == 1 &&
          container.exists(directoryProvider) &&
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
      reason: 'warmup should create and complete directoryProvider',
    );
    await _settle();
    expect(api.configCalls, 1);
    expect(api.folderCalls, 1);
    expect(api.directoryCalls, 1);
    expect(container.read(directoryProvider).index, isNotNull);
  });

  test('预热：首页请求失败后仍自动拉取目录', () async {
    final container = containerFor(
      extra: [
        recentScenesProvider.overrideWith(
          (ref) async => throw const StashApiException('offline'),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(directoryWarmupProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          api.configCalls == 1 &&
          container.exists(directoryProvider) &&
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
      reason: 'home failure must not block warmup',
    );
    await _settle();
    expect(api.configCalls, 1);
  });

  test('预热：切换服务器重新拉取，旧响应不污染新服务器，删除活动服务器不报错', () async {
    final apiA = _FakeApi()
      ..folders = const [ServerFolder(id: '1', path: '/media')]
      ..videos = [_video('a1', '/media/a.mp4')];
    final apiB = _FakeApi()
      ..folders = const [ServerFolder(id: '9', path: '/media')]
      ..videos = [_video('b1', '/media/b.mp4')];
    final gateA = Completer<void>();
    apiA.directoryGates[1] = gateA;
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = containerFor(
      session: session,
      apiFor: (current) => current?.id == 'b' ? apiB : apiA,
      extra: [
        recentScenesProvider.overrideWith(
          (ref) async => const ScenePage(items: [], total: 0),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(directoryWarmupProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          apiA.configCalls == 1 &&
          apiA.directoryCalls == 1,
    );
    container.read(session.notifier).state = _session('b');
    await _waitFor(
      () =>
          apiB.configCalls == 1 &&
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
    );
    await _settle();
    expect(container.read(directoryProvider).index!.videos.keys, ['b1']);

    gateA.complete();
    await _settle();
    expect(container.read(directoryProvider).index!.videos.keys, ['b1']);
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('directory_index_v2_a'), isNull);
    expect(prefs.getString('directory_index_v2_b'), isNotNull);

    final configsBeforeDelete = apiA.configCalls + apiB.configCalls;
    container.read(session.notifier).state = null;
    await _settle();
    await _settle();
    final state = container.read(directoryProvider);
    expect(state.loading, isFalse);
    expect(state.index, isNull);
    expect(apiA.configCalls + apiB.configCalls, configsBeforeDelete);
    expect(apiA.folderCalls, 1);
    expect(apiB.folderCalls, 1);
  });

  test('v1 快照兼容：启动恢复为完整索引，完整拉取后保存到 v2', () async {
    const folders = [ServerFolder(id: '1', path: '/media')];
    SharedPreferences.setMockInitialValues({
      'directory_index_v1_a': _snapshotJson(
        videos: [_video('old', '/media/old.mp4')],
        folders: folders,
      ),
    });
    api.folders = folders;
    api.videos = [_video('new', '/media/new.mp4')];
    final gate = Completer<void>();
    api.directoryGates[1] = gate;

    final container = containerFor();
    addTearDown(container.dispose);
    final sub = container.listen(directoryProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          api.configCalls == 1 &&
          api.folderCalls == 1 &&
          api.directoryCalls == 1,
      reason: '恢复 v1 快照后应发起完整拉取',
    );
    await _settle();

    var state = container.read(directoryProvider);
    expect(state.index, isNotNull);
    expect(state.index!.videos.keys, ['old']);
    expect(state.complete, isTrue);
    expect(state.loading, isTrue);
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('directory_index_v2_a'), isNull);

    gate.complete();
    await _waitFor(
      () =>
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
      reason: '完整拉取后应完成并保存 v2',
    );
    await _settle();

    state = container.read(directoryProvider);
    expect(state.index!.videos.keys, ['new']);
    expect(state.error, isNull);
    prefs = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(prefs.getString('directory_index_v2_a')!)
            as Map<String, dynamic>;
    expect(
      (saved['videos'] as List).map((row) => (row as Map)['id']),
      ['new'],
    );
  });

  test('损坏缓存：非法 v2 JSON 不崩溃，重新拉取完整索引并覆盖缓存', () async {
    const folders = [ServerFolder(id: '1', path: '/media')];
    SharedPreferences.setMockInitialValues({
      'directory_index_v2_a': '{not-valid-json',
    });
    api.folders = folders;
    api.videos = [_video('v1', '/media/a.mp4')];

    final container = containerFor();
    addTearDown(container.dispose);
    final sub = container.listen(directoryProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          api.configCalls == 1 &&
          container.read(directoryProvider).complete &&
          !container.read(directoryProvider).loading,
      reason: '损坏缓存应回退为完整拉取',
    );
    await _settle();

    final state = container.read(directoryProvider);
    expect(state.error, isNull);
    expect(state.index, isNotNull);
    expect(state.index!.videos.keys, ['v1']);
    final prefs = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(prefs.getString('directory_index_v2_a')!)
            as Map<String, dynamic>;
    expect(
      (saved['videos'] as List).map((row) => (row as Map)['id']),
      ['v1'],
    );
  });

  test('恢复进行中调用 refreshAfterScan：等待恢复与在途请求后追加一轮并等待结果', () async {
    const folders = [ServerFolder(id: '1', path: '/media')];
    SharedPreferences.setMockInitialValues({
      'directory_index_v2_a': _snapshotJson(
        videos: [_video('old', '/media/old.mp4')],
        folders: folders,
      ),
    });
    api.folders = folders;
    api.videos = [_video('new', '/media/new.mp4')];
    final gate = Completer<void>();
    api.directoryGates[1] = gate;

    final container = containerFor();
    addTearDown(container.dispose);
    final sub = container.listen(directoryProvider, (_, _) {});
    addTearDown(sub.close);

    var done = false;
    final afterScan = container
        .read(directoryProvider.notifier)
        .refreshAfterScan()
        .whenComplete(() => done = true);
    await _waitFor(() => api.directoryCalls == 1, reason: '恢复拉取应挂起');
    await _settle();

    expect(api.configCalls, 1);
    expect(done, isFalse, reason: '恢复与在途请求未完成前不应返回');

    gate.complete();
    await afterScan;
    await _settle();

    expect(api.configCalls, 2, reason: '恢复后应追加一轮');
    expect(api.directoryCalls, 2);
    final state = container.read(directoryProvider);
    expect(state.loading, isFalse);
    expect(state.complete, isTrue);
    expect(state.index!.videos.keys, ['new']);
  });

  test('complete 从 true 切到 false 时图片 Provider 清空旧结果且不发请求', () async {
    const scope = (path: '/media', recursive: false);
    const query = (
      path: '/media',
      recursive: false,
      byDate: false,
      descending: false,
    );
    const dateQuery = (
      path: '/media',
      recursive: false,
      byDate: true,
      descending: true,
    );
    final controller = _MutableDirectory(
      DirectoryState(
        loading: false,
        complete: true,
        index: DirectoryIndex(
          videos: {'v1': _video('v1', '/media/a.mp4')},
          scanRoots: const ['/media'],
          updatedAt: DateTime.utc(2026, 1, 1),
          folders: const [ServerFolder(id: '1', path: '/media')],
        ),
      ),
    );
    api.findImageItems = const [
      StashImage(
        id: 'img1',
        title: '第1张',
        thumbnailUrl: '',
        imageUrl: '',
        width: 640,
        height: 480,
        filePaths: ['/media/pic.jpg'],
      ),
    ];
    final container = containerFor(
      extra: [directoryProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);
    final countSub = container.listen(
      directoryImageCountProvider(scope),
      (_, _) {},
    );
    final orderSub = container.listen(
      directoryImageOrderProvider(scope),
      (_, _) {},
    );
    final imagesSub = container.listen(
      directoryImagesProvider(query),
      (_, _) {},
    );
    final dateSub = container.listen(
      directoryImagesProvider(dateQuery),
      (_, _) {},
    );
    addTearDown(countSub.close);
    addTearDown(orderSub.close);
    addTearDown(imagesSub.close);
    addTearDown(dateSub.close);

    await _waitFor(
      () =>
          api.findImagesCalls == 1 &&
          api.imageIndexPageCalls == 1 &&
          api.imagesByIdsCalls == 1 &&
          api.imageCountsCalls > 0 &&
          container
                  .read(directoryImagesProvider(dateQuery))
                  .asData
                  ?.value
                  .items
                  .length ==
              1 &&
          container
                  .read(directoryImagesProvider(query))
                  .asData
                  ?.value
                  .items
                  .length ==
              1,
      reason: '完整索引下应加载旧图片结果',
    );
    await _settle();
    final countsBefore = api.imageCountsCalls;

    controller.update(
      DirectoryState(
        loading: true,
        complete: false,
        index: _treeIndex(),
      ),
    );
    await _waitFor(
      () =>
          container
                  .read(directoryImagesProvider(dateQuery))
                  .asData
                  ?.value
                  .items
                  .isEmpty ==
              true &&
          container
                  .read(directoryImagesProvider(query))
                  .asData
                  ?.value
                  .items
                  .isEmpty ==
              true,
      reason: 'complete 为 false 后应清空旧结果',
    );
    await _settle();

    expect(
      container.read(directoryImagesProvider(dateQuery)).asData?.value.items,
      isEmpty,
    );
    expect(
      container.read(directoryImagesProvider(query)).asData?.value.items,
      isEmpty,
    );
    expect(await container.read(directoryImageOrderProvider(scope).future), isEmpty);
    expect(await container.read(directoryImageCountProvider(scope).future), isNull);
    expect(api.findImagesCalls, 1, reason: 'complete 为 false 不应再请求图片');
    expect(api.imageIndexPageCalls, 1);
    expect(api.imagesByIdsCalls, 1);
    expect(api.imageCountsCalls, countsBefore);
  });

  test('DirectoryImagesController 状态带正确 hiddenKey，隐藏变化后 hiddenKey 随之变化', () async {
    const query = (
      path: '/media',
      recursive: true,
      byDate: true,
      descending: true,
    );
    final controller = _MutableDirectory(
      DirectoryState(
        loading: false,
        complete: true,
        index: DirectoryIndex(
          videos: const {},
          scanRoots: const ['/media'],
          updatedAt: DateTime.utc(2026, 1, 1),
          folders: const [
            ServerFolder(id: '1', path: '/media'),
            ServerFolder(id: '2', path: '/media/secret'),
          ],
        ),
      ),
    );
    api.findImageItems = const [
      StashImage(
        id: 'i1',
        title: '可见图片',
        thumbnailUrl: '',
        imageUrl: '',
        width: 640,
        height: 480,
        filePaths: ['/media/a.jpg'],
      ),
    ];
    final container = containerFor(
      extra: [directoryProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);
    final sub = container.listen(directoryImagesProvider(query), (_, _) {});
    addTearDown(sub.close);

    await _waitFor(
      () =>
          api.findImagesCalls == 1 &&
          container.read(directoryImagesProvider(query)).asData?.value.items
                  .isNotEmpty ==
              true,
      reason: '初始图片应加载完成',
    );
    var state = container.read(directoryImagesProvider(query)).requireValue;
    expect(state.hiddenKey, jsonEncode(const <String>[]));
    expect(state.items.single.id, 'i1');

    controller.update(
      DirectoryState(
        loading: false,
        complete: true,
        index: DirectoryIndex(
          videos: const {},
          scanRoots: const ['/media'],
          updatedAt: DateTime.utc(2026, 1, 1),
          folders: const [
            ServerFolder(id: '1', path: '/media'),
            ServerFolder(id: '2', path: '/media/secret'),
          ],
        ),
        hidden: const {'/media/secret'},
      ),
    );
    await _waitFor(
      () =>
          api.findImagesCalls == 2 &&
          container.read(directoryImagesProvider(query)).asData?.value.hiddenKey ==
              jsonEncode(const ['/media/secret']),
      reason: '隐藏变化后应重新加载并更新 hiddenKey',
    );
    state = container.read(directoryImagesProvider(query)).requireValue;
    expect(state.hiddenKey, isNot(jsonEncode(const <String>[])));
    expect(api.findImagesFilters.last, isNot(equals(api.findImagesFilters.first)));
    expect(
      jsonEncode(api.findImagesFilters.last),
      contains('"NOT":{"parent_folder":{"value":["2"]'),
      reason: '隐藏变化后的过滤条件应排除隐藏目录（folderId 2）',
    );
  });

  testWidgets(
    '纯图片目录仅目录树阶段不自动切换，完整索引到达后自动切到图片模式与添加时间降序',
    (tester) async {
      api.folders = const [
        ServerFolder(id: '1', path: '/media'),
        ServerFolder(id: '2', path: '/media/sub'),
      ];
      api.videos = const [];
      api.findImageItems = const [
        StashImage(
          id: 'i1',
          title: '图片1',
          thumbnailUrl: '',
          imageUrl: '',
          width: 640,
          height: 480,
          filePaths: ['/media/pic.jpg'],
        ),
      ];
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
            activeServerSessionProvider.overrideWith((ref) => _session()),
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(() => controller),
            scanProvider.overrideWith(_IdleScan.new),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const DirectoryScreen(path: '/media'),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      // 仅目录树阶段不自动切换：仍为视频模式、文件名升序，显示中性占位。
      expect(find.text('文件名 ↑'), findsOneWidget);
      expect(find.text('添加时间 ↓'), findsNothing);
      expect(find.text('内容加载中…'), findsOneWidget);
      expect(find.text('正在加载图片…'), findsNothing);
      expect(api.findImagesCalls, 0);
      var chips = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .toList();
      expect(chips[0].selected, isTrue, reason: '视频应为选中态');
      expect(chips[1].selected, isFalse, reason: '图片应为未选中态');

      // 完整索引到达且视频数为 0：自动切到图片模式，默认添加时间降序。
      controller.update(
        DirectoryState(
          loading: false,
          complete: true,
          index: DirectoryIndex(
            videos: const {},
            scanRoots: const ['/media'],
            updatedAt: DateTime.utc(2026, 1, 1),
            folders: const [
              ServerFolder(id: '1', path: '/media'),
              ServerFolder(id: '2', path: '/media/sub'),
            ],
          ),
        ),
      );
      for (var i = 0; i < 100; i++) {
        if (find.text('图片1').evaluate().isNotEmpty) break;
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 20));
      expect(api.findImagesCalls, greaterThan(0));
      expect(find.text('添加时间 ↓'), findsOneWidget);
      expect(find.text('文件名 ↑'), findsNothing);
      expect(find.text('内容加载中…'), findsNothing);
      expect(find.text('图片1'), findsOneWidget);
      chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).toList();
      expect(chips[0].selected, isFalse, reason: '视频应为未选中态');
      expect(chips[1].selected, isTrue, reason: '图片应为选中态');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
