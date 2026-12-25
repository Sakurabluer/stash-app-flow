import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/features/scanning/scan_widgets.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  int submissions = 0;
  final scanPaths = <String?>[];
  int jobQueueCalls = 0;
  int scanConfigCalls = 0;
  List<ScanJob> queue = [];
  final jobs = <String, ScanJob?>{};
  Completer<void>? queueGate;
  final findJobCalls = <String>[];
  final scanHandlers = <Future<String> Function()>[];
  final sceneRequests = <List<String>>[];

  @override
  Future<ScanConfiguration> scanConfiguration() async {
    scanConfigCalls++;
    return const ScanConfiguration(
      roots: ['/media', '/videos'],
      generateCovers: false,
    );
  }

  @override
  Future<List<ScanJob>> jobQueue() async {
    jobQueueCalls++;
    if (queueGate != null) await queueGate!.future;
    return List.of(queue);
  }

  @override
  Future<ScanJob?> findJob(String id) async {
    findJobCalls.add(id);
    if (jobs.containsKey(id)) return jobs[id];
    return ScanJob(id: id, status: 'RUNNING', description: 'Scanning');
  }

  @override
  Future<String> scan({String? path, bool generatePreviews = false}) async {
    submissions++;
    scanPaths.add(path);
    final handler = scanHandlers.isNotEmpty ? scanHandlers.removeAt(0) : null;
    return handler != null ? handler() : 'job-$submissions';
  }

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    sceneRequests.add(List.of(ids));
    return const [];
  }
}

class _BlockingDirectory extends DirectoryController {
  _BlockingDirectory(this.release, this.index);
  final Completer<void> release;
  final DirectoryIndex index;
  int refreshes = 0;

  @override
  DirectoryState build() => DirectoryState(loading: false, index: index);

  @override
  Future<void> refresh() async {
    refreshes++;
    await release.future;
  }

  @override
  Future<void> refreshAfterScan() async {
    refreshes++;
    await release.future;
  }
}

class _BlockingLibrary extends LibraryController {
  _BlockingLibrary(this.release);
  final Completer<void> release;
  int refreshes = 0;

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
  Future<void> refresh() async {
    refreshes++;
    await release.future;
  }
}

class _FixedDirectory extends DirectoryController {
  _FixedDirectory(this.fixed);
  final DirectoryState fixed;

  @override
  DirectoryState build() => fixed;
}

class _FixedScan extends ScanController {
  _FixedScan(this.fixed);
  final ScanState fixed;

  @override
  ScanState build() => fixed;
}

class _EmptyImages extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

ServerSession _session(String id) => ServerSession(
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

DirectoryIndex _mediaIndex({
  Map<String, DirectoryVideo>? videos,
  List<ServerFolder>? folders,
}) => DirectoryIndex(
  videos: videos ?? const {},
  scanRoots: ['/media'],
  updatedAt: DateTime.utc(2026),
  folders: folders ?? const [ServerFolder(id: '1', path: '/media')],
);

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
}) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 10));
  }
  fail('条件未满足：$reason');
}

DirectoryIndex _videoIndex() => _mediaIndex(
  videos: {
    'v': DirectoryVideo(id: 'v', createdAt: '', paths: const ['/media/v.mp4']),
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  testWidgets('扫描按钮与菜单的可用状态和 ScanState.blocked 一致', (tester) async {
    final cases = <ScanState>[
      const ScanState(),
      const ScanState(busy: true),
      const ScanState(checking: true),
      const ScanState(refreshing: true),
      const ScanState(uncertain: true),
      const ScanState(
        job: ScanJob(id: 'j', status: 'READY', description: 'Scanning'),
      ),
      const ScanState(
        job: ScanJob(id: 'j', status: 'FINISHED', description: 'Scanning'),
      ),
    ];
    const expectedBlocked = [false, true, true, true, true, true, false];

    for (var i = 0; i < cases.length; i++) {
      // 每次使用独立 ProviderScope，避免不同 override 数量复用同一个容器。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      final state = cases[i];
      expect(state.blocked, expectedBlocked[i], reason: 'blocked case $i');

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [scanProvider.overrideWith(() => _FixedScan(state))],
          child: const MaterialApp(
            home: Scaffold(body: ScanAction(path: '/media')),
          ),
        ),
      );
      await tester.pump();
      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(
        button.onPressed,
        state.blocked ? isNull : isNotNull,
        reason: 'ScanAction case $i',
      );
      expect(
        button.tooltip,
        state.blocked ? '扫描任务处理中，请查看状态' : '扫描此目录',
        reason: 'ScanAction tooltip case $i',
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            scanProvider.overrideWith(() => _FixedScan(state)),
            directoryProvider.overrideWith(
              () => _FixedDirectory(
                DirectoryState(loading: false, index: _mediaIndex()),
              ),
            ),
            directoryImageCountProvider.overrideWith((ref, arg) async => 0),
            folderImageCountsProvider.overrideWith(
              (ref, arg) async => const <String, int>{},
            ),
            directoryImagesProvider.overrideWith(_EmptyImages.new),
          ],
          child: const MaterialApp(home: DirectoryScreen(path: '/media')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pump(const Duration(milliseconds: 500));
      final item = tester.widget<PopupMenuItem<String>>(
        find.widgetWithText(PopupMenuItem<String>, '扫描此目录'),
      );
      expect(item.enabled, !state.blocked, reason: '扫描菜单 case $i');
      Navigator.of(tester.element(find.byType(DirectoryScreen))).pop();
      await tester.pump(const Duration(milliseconds: 500));
    }
  });

  testWidgets('扫描完成后的刷新挂起时禁止操作、明确报错且不新增提交', (tester) async {
    SharedPreferences.setMockInitialValues({'scan_job_v1_a': 'job-1'});
    final release = Completer<void>();
    final api = _FakeApi();
    api.jobs['job-1'] = const ScanJob(
      id: 'job-1',
      status: 'FINISHED',
      description: 'Scanning',
    );
    final dir = _BlockingDirectory(release, _videoIndex());
    final lib = _BlockingLibrary(release);
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session('a')),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(() => dir),
        libraryProvider.overrideWith(() => lib),
        directoryImageCountProvider.overrideWith((ref, arg) async => 0),
        folderImageCountsProvider.overrideWith(
          (ref, arg) async => const <String, int>{},
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(scanProvider, (_, _) {});
    addTearDown(sub.close);

    await tester.pump();
    await _pumpUntil(
      tester,
      () => container.read(scanProvider).refreshing,
      reason: '扫描完成后的刷新应先挂起',
    );
    final pending = container.read(scanProvider);
    expect(pending.job?.status, 'FINISHED');
    expect(pending.refreshing, isTrue);
    expect(pending.blocked, isTrue);
    expect(dir.refreshes, 1);
    expect(lib.refreshes, 1);
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: ScanAction(path: '/media')),
        ),
      ),
    );
    await tester.pump();
    final button = tester.widget<IconButton>(find.byType(IconButton));
    expect(button.onPressed, isNull);
    expect(button.tooltip, '扫描任务处理中，请查看状态');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DirectoryScreen(path: '/media')),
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
    await container.read(scanProvider.notifier).start(path: '/media');
    final rejected = container.read(scanProvider);
    expect(rejected.error, '正在检查或刷新扫描状态，请稍候再试。');
    expect(rejected.blocked, isTrue);
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);
    expect(api.jobQueueCalls, queueBefore);

    await tester.pump();
    await tester.tap(find.byTooltip('展开详情'));
    await tester.pump();
    expect(find.text('正在检查或刷新扫描状态，请稍候再试。'), findsOneWidget);

    release.complete();
    await _pumpUntil(
      tester,
      () =>
          !container.read(scanProvider).refreshing &&
          !container.read(scanProvider).checking,
      reason: '刷新结束后应解除阻塞',
    );
    final done = container.read(scanProvider);
    expect(done.blocked, isFalse);
    expect(done.error, '正在检查或刷新扫描状态，请稍候再试。');
    expect(api.submissions, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('检查进行中在确认弹窗点开始扫描会明确报错且不提交', (tester) async {
    final api = _FakeApi();
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session('a')),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(
          () => _FixedDirectory(
            DirectoryState(loading: false, index: _videoIndex()),
          ),
        ),
        libraryProvider.overrideWith(
          () => _BlockingLibrary(Completer<void>()..complete()),
        ),
        directoryImageCountProvider.overrideWith((ref, arg) async => 0),
        folderImageCountsProvider.overrideWith(
          (ref, arg) async => const <String, int>{},
        ),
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

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DirectoryScreen(path: '/media')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描此目录'));
    await tester.pumpAndSettle();
    expect(find.text('开始扫描'), findsOneWidget);

    api.queueGate = Completer<void>();
    unawaited(container.read(scanProvider.notifier).check());
    await tester.pump();
    expect(container.read(scanProvider).checking, isTrue);
    expect(container.read(scanProvider).blocked, isTrue);

    await tester.tap(find.text('开始扫描'));
    await tester.pumpAndSettle();

    final rejected = container.read(scanProvider);
    expect(rejected.error, '正在检查或刷新扫描状态，请稍候再试。');
    expect(rejected.blocked, isTrue);
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);
    expect(find.text('开始扫描'), findsNothing);

    await tester.tap(find.byTooltip('展开详情'));
    await tester.pump();
    expect(find.text('正在检查或刷新扫描状态，请稍候再试。'), findsOneWidget);

    api.queueGate!.complete();
    await _pumpUntil(
      tester,
      () => !container.read(scanProvider).checking,
      reason: '检查应结束',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('接管队列中的不同任务时不沿用原目录，未知范围重试要求重新选择', (tester) async {
    final meta = jsonEncode({
      'v': 2,
      'jobId': 'job-a',
      'submissionId': null,
      'scope': 'path',
      'path': '/media/sub',
      'generatePreviews': false,
      'submittedAt': 1,
      'refreshPending': false,
    });
    SharedPreferences.setMockInitialValues({
      'scan_job_v1_a': 'job-a',
      'scan_job_meta_v1_a': meta,
    });
    final api = _FakeApi();
    api.jobs['job-a'] = const ScanJob(
      id: 'job-a',
      status: 'RUNNING',
      description: 'Scanning',
    );
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session('a')),
        stashApiProvider.overrideWith((ref) => api),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(scanProvider, (_, _) {});
    addTearDown(sub.close);

    await tester.pump();
    await _pumpUntil(
      tester,
      () => container.read(scanProvider).job?.id == 'job-a',
      reason: '先恢复任务 A',
    );
    expect(container.read(scanProvider).path, '/media/sub');
    expect(container.read(scanProvider).scopeKnown, isTrue);

    // A 消失，队列中只剩 B。
    api.jobs['job-a'] = null;
    api.queue = const [
      ScanJob(id: 'job-b', status: 'READY', description: 'Scan queue'),
    ];
    await container.read(scanProvider.notifier).check();
    await tester.pump();

    final adopted = container.read(scanProvider);
    expect(adopted.job?.id, 'job-b');
    expect(adopted.job?.status, 'READY');
    expect(adopted.path, isNull, reason: '不得沿用 A 的目录');
    expect(adopted.scopeKnown, isFalse, reason: '无法确认 B 的扫描范围');
    expect(adopted.blocked, isTrue);
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('scan_job_v1_a'), 'job-b');
    final stored =
        jsonDecode(preferences.getString('scan_job_meta_v1_a')!)
            as Map<String, dynamic>;
    expect(stored['scope'], 'unknown');
    expect(stored['path'], isNull);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ScanStatusCard())),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('展开详情'));
    await tester.pump();
    expect(find.textContaining('/media/sub'), findsNothing);
    expect(find.text('重新扫描'), findsNothing);

    // B 失败后，重试入口不得自动按 A 的目录提交。
    api.jobs['job-b'] = const ScanJob(
      id: 'job-b',
      status: 'FAILED',
      description: 'Scan queue',
      error: 'Disk unavailable',
    );
    await container.read(scanProvider.notifier).check();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    final failed = container.read(scanProvider);
    expect(failed.job?.status, 'FAILED');
    expect(failed.path, isNull);
    expect(failed.scopeKnown, isFalse);

    await tester.tap(find.text('重新扫描'));
    await tester.pumpAndSettle();
    expect(find.text('无法确认原扫描范围'), findsOneWidget);
    expect(find.text('扫描媒体库'), findsNothing);
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.submissions, 0);
    expect(api.scanPaths, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('切走又切回后匹配的迟到回执恢复跟踪，且不影响 B 的持久化记录', (tester) async {
    final metaB = jsonEncode({
      'v': 2,
      'jobId': 'job-b',
      'submissionId': null,
      'scope': 'all',
      'path': null,
      'generatePreviews': false,
      'submittedAt': 1,
      'refreshPending': false,
    });
    SharedPreferences.setMockInitialValues({
      'scan_job_v1_b': 'job-b',
      'scan_job_meta_v1_b': metaB,
    });
    final apiA = _FakeApi();
    final apiB = _FakeApi();
    apiB.jobs['job-b'] = const ScanJob(
      id: 'job-b',
      status: 'RUNNING',
      description: 'Scanning',
    );
    final receipt = Completer<String>();
    apiA.scanHandlers.add(() => receipt.future);
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith((ref) {
          final current = ref.watch(session);
          return current?.id == 'a' ? apiA : apiB;
        }),
        directoryProvider.overrideWith(
          () => _FixedDirectory(
            DirectoryState(loading: false, index: _mediaIndex()),
          ),
        ),
        libraryProvider.overrideWith(
          () => _BlockingLibrary(Completer<void>()..complete()),
        ),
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
          apiA.jobQueueCalls >= 1,
      reason: 'A 初始检查应完成',
    );

    final start = container.read(scanProvider.notifier).start(path: '/media');
    await _pumpUntil(tester, () => apiA.submissions == 1, reason: 'A 应已提交扫描');
    expect(apiA.scanPaths, ['/media']);
    await tester.pump();

    // 切到服务器 B。
    container.read(session.notifier).state = _session('b');
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          container.read(scanProvider).job?.id == 'job-b' &&
          !container.read(scanProvider).checking,
      reason: 'B 应恢复自己的任务',
    );
    expect(container.read(scanProvider).job?.status, 'RUNNING');
    expect(container.read(scanProvider).scopeKnown, isTrue);
    expect(apiB.submissions, 0);

    // 切回 A：恢复时队列暂空，仍处于待确认且不自动重提。
    container.read(session.notifier).state = _session('a');
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          container.read(scanProvider).uncertain &&
          !container.read(scanProvider).checking &&
          apiA.jobQueueCalls >= 2,
      reason: 'A 恢复后应先确认队列为空',
    );
    expect(container.read(scanProvider).job, isNull);
    expect(container.read(scanProvider).path, '/media');
    expect(container.read(scanProvider).error, contains('未发现正在运行的扫描'));
    expect(apiA.submissions, 1);

    // A 的提交回执到达：记录归属 A，不覆盖 B 的记录。
    receipt.complete('job-a');
    await start;
    await tester.pump();

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('scan_job_v1_a'), 'job-a');
    final storedA =
        jsonDecode(preferences.getString('scan_job_meta_v1_a')!)
            as Map<String, dynamic>;
    expect(storedA['jobId'], 'job-a');
    expect(storedA['scope'], 'path');
    expect(storedA['path'], '/media');
    expect(preferences.getString('scan_job_v1_b'), 'job-b');
    expect(preferences.getString('scan_job_meta_v1_b'), metaB);
    expect(apiB.submissions, 0);

    // 后续轮询通过记录跟踪到 A 的任务。
    await tester.pump(const Duration(seconds: 5));
    await _pumpUntil(
      tester,
      () => container.read(scanProvider).job?.id == 'job-a',
      reason: '后续轮询应恢复跟踪任务 A',
    );
    final tracked = container.read(scanProvider);
    expect(tracked.job?.status, 'RUNNING');
    expect(tracked.path, '/media');
    expect(tracked.scopeKnown, isTrue);
    expect(tracked.uncertain, isFalse);
    expect(apiA.findJobCalls, contains('job-a'));
    expect(apiA.submissions, 1);
    expect(apiB.submissions, 0);

    // 取消前台轮询计时器并释放容器后结束用例。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    container.read(session.notifier).state = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    container.dispose();
    await tester.pump();
  });

  testWidgets('迟到回执不覆盖之后提交的新任务', (tester) async {
    final apiA = _FakeApi();
    final apiB = _FakeApi();
    final receipt = Completer<String>();
    apiA.scanHandlers.add(() => receipt.future);
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith((ref) {
          final current = ref.watch(session);
          return current?.id == 'a' ? apiA : apiB;
        }),
        directoryProvider.overrideWith(
          () => _FixedDirectory(
            DirectoryState(loading: false, index: _mediaIndex()),
          ),
        ),
        libraryProvider.overrideWith(
          () => _BlockingLibrary(Completer<void>()..complete()),
        ),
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
          apiA.jobQueueCalls >= 1,
      reason: 'A 初始检查应完成',
    );

    final oldStart = container
        .read(scanProvider.notifier)
        .start(path: '/media');
    await _pumpUntil(tester, () => apiA.submissions == 1, reason: '旧提交应开始');
    await tester.pump();

    container.read(session.notifier).state = _session('b');
    await tester.pump();
    await _pumpUntil(
      tester,
      () => !container.read(scanProvider).checking && apiB.jobQueueCalls >= 1,
      reason: 'B 检查应完成',
    );
    container.read(session.notifier).state = _session('a');
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          container.read(scanProvider).uncertain &&
          !container.read(scanProvider).checking &&
          apiA.jobQueueCalls >= 2,
      reason: 'A 恢复后应进入待确认',
    );

    await container.read(scanProvider.notifier).resolvePending();
    await tester.pump();
    expect(container.read(scanProvider).uncertain, isFalse);

    // 提交一个新任务（回执立即返回）。
    await container.read(scanProvider.notifier).start(path: '/videos');
    await tester.pump();
    final newer = container.read(scanProvider);
    expect(apiA.submissions, 2);
    expect(apiA.scanPaths, ['/media', '/videos']);
    expect(newer.job?.id, 'job-2');
    expect(newer.path, '/videos');
    expect(newer.scopeKnown, isTrue);

    final before = await SharedPreferences.getInstance();
    final metaBefore = before.getString('scan_job_meta_v1_a');

    // 旧提交迟到回执到达，不得覆盖新记录或当前状态。
    receipt.complete('job-old');
    await oldStart;
    await tester.pump();

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('scan_job_v1_a'), 'job-2');
    expect(preferences.getString('scan_job_meta_v1_a'), metaBefore);
    final stored =
        jsonDecode(preferences.getString('scan_job_meta_v1_a')!)
            as Map<String, dynamic>;
    expect(stored['jobId'], 'job-2');
    expect(stored['path'], '/videos');
    expect(container.read(scanProvider).job?.id, 'job-2');
    expect(container.read(scanProvider).path, '/videos');
    expect(apiB.submissions, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    container.read(session.notifier).state = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    container.dispose();
    await tester.pump();
  });
}
