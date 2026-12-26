import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/app.dart';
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
        sceneCount: 0,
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
      videos: {},
      scanRoots: ['/pictures'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '10', path: '/pictures')],
    ),
  );
}

class _Scan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

class _FavoriteScenes extends FavoriteScenesController {
  @override
  Future<FavoriteScenesState> build() async => const FavoriteScenesState();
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

const _testScene = Scene(
  id: 's1',
  title: '测试视频',
  fileName: 'test.mp4',
  filePath: '',
  details: '',
  date: null,
  rating100: null,
  playCount: 0,
  resumeSeconds: 0,
  screenshotUrl: '',
  streamUrl: '',
  durationSeconds: 120,
  width: 1920,
  height: 1080,
  sizeBytes: 1048576,
  tags: [],
);

void main() {
  late int systemPopCount;

  Future<void> pumpApp(
    WidgetTester tester, {
    List<Scene> recentScenes = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverSessionProvider.overrideWith(_Server.new),
          scanProvider.overrideWith(_Scan.new),
          directoryProvider.overrideWith(_Directory.new),
          directoryImagesProvider.overrideWith(_Images.new),
          directoryImageCountProvider.overrideWith((ref, arg) async => 0),
          folderImageCountsProvider.overrideWith(
            (ref, arg) async => {'/pictures': 0},
          ),
          recentScenesProvider.overrideWith(
            (ref) async =>
                ScenePage(items: recentScenes, total: recentScenes.length),
          ),
          recommendedScenesProvider.overrideWith(
            (ref) async => const ScenePage(items: [], total: 0),
          ),
          continueWatchingProvider.overrideWith(
            (ref) async => const <Scene>[],
          ),
          featuredSceneProvider.overrideWith((ref) async => null),
          libraryProvider.overrideWith(_Library.new),
          favoriteScenesProvider.overrideWith(_FavoriteScenes.new),
          tagsProvider.overrideWith((ref) async => const []),
        ],
        child: const StashApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pressSystemBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
  }

  void expectOnHome(WidgetTester tester) {
    final nav = find.byType(NavigationBar);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 0);
    expect(find.text('STASH FLOW'), findsOneWidget);
  }

  Future<void> settleExitPromptTimer(WidgetTester tester) async {
    // 等待退出提示的内部 2 秒计时器自然结束，确保测试结束时无残留 timer。
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    systemPopCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') {
            systemPopCount += 1;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  for (final (index, label) in const [
    (1, '媒体库'),
    (2, '收藏'),
    (3, '全部'),
    (4, '设置'),
  ]) {
    testWidgets('系统返回在“$label”根页面回到首页且不退出', (tester) async {
      await pumpApp(tester);
      final nav = find.byType(NavigationBar);
      await tester.tap(find.descendant(of: nav, matching: find.text(label)));
      await tester.pumpAndSettle();
      expect(tester.widget<NavigationBar>(nav).selectedIndex, index);

      await pressSystemBack(tester);
      await tester.pumpAndSettle();

      expectOnHome(tester);
      expect(systemPopCount, 0);
      expect(tester.takeException(), isNull);
      await settleExitPromptTimer(tester);
    });
  }

  for (final label in const ['媒体库', '收藏', '全部', '设置']) {
    testWidgets('点击底栏“$label”后未等页面构建立即系统返回，回到首页且不退出', (
      tester,
    ) async {
      await pumpApp(tester);
      final nav = find.byType(NavigationBar);
      await tester.tap(find.descendant(of: nav, matching: find.text(label)));

      // 不插入任何帧：新分支 Navigator 尚未构建时系统返回到达。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expectOnHome(tester);
      expect(systemPopCount, 0);
      expect(tester.takeException(), isNull);
      await settleExitPromptTimer(tester);
    });
  }

  testWidgets('首页提示后点击底栏未等页面构建立即系统返回，仍回到首页且不退出', (
    tester,
  ) async {
    await pumpApp(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);

    final nav = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: nav, matching: find.text('媒体库')));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expectOnHome(tester);
    expect(find.text('再按一次返回退出'), findsNothing);
    expect(systemPopCount, 0);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('启动与切换底栏后保持由 Flutter 接管系统返回，不会直接退出', (tester) async {
    final frameworkHandlesBack = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') {
            systemPopCount += 1;
          }
          if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
            frameworkHandlesBack.add(call.arguments as bool);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'flutter/lifecycle',
            const StringCodec().encodeMessage(
              AppLifecycleState.resumed.toString(),
            ),
            (_) {},
          ),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'flutter/lifecycle',
          const StringCodec().encodeMessage(
            AppLifecycleState.resumed.toString(),
          ),
          (_) {},
        );

    await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(frameworkHandlesBack, isNotEmpty);
    expect(frameworkHandlesBack.last, isTrue);

    final nav = find.byType(NavigationBar);
    for (final label in const ['媒体库', '收藏', '全部', '设置']) {
      await tester.tap(find.descendant(of: nav, matching: find.text(label)));
      await tester.pumpAndSettle();
      // 切换分支后框架仍须接管返回；若为 false，Android 会取消注册返回回调，
      // 系统手势会直接退出应用。
      expect(frameworkHandlesBack.last, isTrue, reason: '切换到“$label”后');

      await pressSystemBack(tester);
      await tester.pumpAndSettle();
      expectOnHome(tester);
      expect(frameworkHandlesBack.last, isTrue, reason: '从“$label”返回首页后');
      expect(systemPopCount, 0);
      await settleExitPromptTimer(tester);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页第一次返回提示再按一次，2秒内第二次返回退出', (tester) async {
    await pumpApp(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);
    expectOnHome(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(systemPopCount, 1);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('首页第一次返回超过2秒后再返回仍只提示不退出', (tester) async {
    await pumpApp(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);

    await tester.pump(const Duration(milliseconds: 2200));
    // 退出提示应随 2 秒计时窗口自动消失。
    expect(find.text('再按一次返回退出'), findsNothing);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();

    expect(systemPopCount, 0);
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expectOnHome(tester);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('首页返回提示后切换底栏会重置退出确认状态', (tester) async {
    await pumpApp(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);

    final nav = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: nav, matching: find.text('媒体库')));
    await tester.pumpAndSettle();
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 1);

    // 切换底栏后旧提示应立即撤销，不能等待计时器自然过期。
    expect(find.text('再按一次返回退出'), findsNothing);

    // 在 2 秒窗口内按返回：应回到首页，不显示退出提示，也不退出。
    await tester.pump(const Duration(milliseconds: 300));
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expectOnHome(tester);
    expect(find.text('再按一次返回退出'), findsNothing);
    expect(systemPopCount, 0);

    // 从非首页根页回到首页不启动确认窗口：再按一次返回只提示不退出。
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);
    expectOnHome(tester);

    // 2 秒内再次返回才退出。
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(systemPopCount, 1);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('首页进入搜索页后系统返回回到首页', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.byTooltip('搜索视频'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expectOnHome(tester);
    expect(systemPopCount, 0);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('“全部”目录子页系统返回回到“全部”根页', (tester) async {
    await pumpApp(tester);
    final nav = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: nav, matching: find.text('全部')));
    await tester.pumpAndSettle();
    expect(find.text('按目录浏览视频和图片'), findsOneWidget);

    await tester.tap(find.text('/pictures'));
    await tester.pumpAndSettle();
    expect(find.text('按目录浏览视频和图片'), findsNothing);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();

    expect(find.text('按目录浏览视频和图片'), findsOneWidget);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);
    expect(systemPopCount, 0);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('首页提示后在2秒内进入搜索页再返回，确认窗口已重置', (tester) async {
    await pumpApp(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);

    await tester.tap(find.byTooltip('搜索视频'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('再按一次返回退出'), findsNothing);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expectOnHome(tester);

    // 距第一次返回仍在 2 秒窗口内：应重新提示且不退出。
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);
    expectOnHome(tester);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('首页提示后在2秒内进入详情页再返回，确认窗口已重置', (tester) async {
    // 放大视口，避免底部退出提示的 SnackBar 遮挡首页“查看详情”按钮。
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, recentScenes: const [_testScene]);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);

    await tester.tap(find.byTooltip('查看详情'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('查看详情'), findsNothing);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expectOnHome(tester);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(systemPopCount, 0);
    expectOnHome(tester);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('“全部”子页进入内容汇总子页后逐级返回，selectedIndex 保持 3', (tester) async {
    await pumpApp(tester);
    final nav = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: nav, matching: find.text('全部')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('/pictures'));
    await tester.pumpAndSettle();
    expect(find.text('全部视频 0'), findsOneWidget);

    await tester.tap(find.text('全部视频 0'));
    await tester.pumpAndSettle();
    expect(find.text('pictures · 内容汇总'), findsOneWidget);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('全部视频 0'), findsOneWidget);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);

    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('按目录浏览视频和图片'), findsOneWidget);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);
    expect(systemPopCount, 0);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('“全部”根页弹出菜单、扫描弹窗和底部面板按系统返回只关闭浮层', (tester) async {
    await pumpApp(tester);
    final nav = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: nav, matching: find.text('全部')));
    await tester.pumpAndSettle();

    // 弹出菜单：返回只关闭菜单。
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('扫描媒体库'), findsOneWidget);
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('扫描媒体库'), findsNothing);
    expect(find.text('再按一次返回退出'), findsNothing);
    expect(systemPopCount, 0);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);

    // 扫描确认弹窗：返回只关闭弹窗。
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描媒体库'));
    await tester.pumpAndSettle();
    expect(find.text('开始扫描'), findsOneWidget);
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('开始扫描'), findsNothing);
    expect(find.text('再按一次返回退出'), findsNothing);
    expect(systemPopCount, 0);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);

    // 目录展示设置底部面板：返回只关闭面板。
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('目录展示设置'));
    await tester.pumpAndSettle();
    expect(find.text('目录展示设置'), findsOneWidget);
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('目录展示设置'), findsNothing);
    expect(find.text('再按一次返回退出'), findsNothing);
    expect(systemPopCount, 0);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 3);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });

  testWidgets('“媒体库”根页打开筛选排序菜单后系统返回只关闭菜单', (tester) async {
    await pumpApp(tester);
    final nav = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: nav, matching: find.text('媒体库')));
    await tester.pumpAndSettle();
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 1);

    // 等待媒体库列表/工具栏渲染。
    expect(find.text('0 部视频'), findsOneWidget);
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(find.text('筛选：不限'), findsOneWidget);
    expect(find.text('排序：添加时间'), findsOneWidget);

    // 第一次系统返回：只关闭菜单，仍在媒体库根页，不提示也不退出。
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('筛选：不限'), findsNothing);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 1);
    expect(find.text('再按一次返回退出'), findsNothing);
    expect(systemPopCount, 0);

    // 第二次系统返回：回到首页且不退出。
    await pressSystemBack(tester);
    await tester.pumpAndSettle();
    expectOnHome(tester);
    expect(systemPopCount, 0);
    expect(tester.takeException(), isNull);
    await settleExitPromptTimer(tester);
  });
}
