import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/features/search/search_screen.dart';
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

List<Scene> _scenes(int start, int count) =>
    List.generate(count, (i) => _scene(start + i));

class _ApiCall {
  _ApiCall(this.page, this.perPage, this.query);
  final int page;
  final int perPage;
  final String? query;
}

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  final calls = <_ApiCall>[];
  int total = 0;
  String? failQuery;
  int pageSize = 30;

  @override
  Future<ScenePage> findScenes({
    int page = 1,
    int perPage = 30,
    String? query,
    String sort = 'created_at',
    String direction = 'DESC',
    String? tagId,
    Map<String, dynamic>? sceneFilter,
  }) async {
    calls.add(_ApiCall(page, perPage, query));
    if (failQuery != null && query == failQuery) {
      throw const StashApiException('模拟请求失败');
    }
    final start = (page - 1) * pageSize;
    final remaining = total - (page - 1) * pageSize;
    final count = remaining <= 0
        ? 0
        : remaining < pageSize
        ? remaining
        : pageSize;
    return ScenePage(items: _scenes(start, count), total: total);
  }
}

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'test',
    name: 'test',
    baseUrl: 'http://test.test',
    version: '0.31.1',
    sceneCount: 0,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

class _EmptyDirectory extends DirectoryController {
  @override
  DirectoryState build() =>
      const DirectoryState(loading: false, complete: false);
}

class _IdleScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

void main() {
  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('SceneSliverGrid', () {
    testWidgets('builds only viewport cards and continues on scroll', (
      tester,
    ) async {
      tester.view.reset();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scenes = _scenes(0, 320);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeServerSessionProvider.overrideWithValue(_session()),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: Scaffold(
              body: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    sliver: SceneSliverGrid(scenes: scenes),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final initial = find
          .byType(SceneCard, skipOffstage: false)
          .evaluate()
          .length;
      expect(initial, greaterThan(0));
      expect(initial, lessThan(50));

      final before = tester
          .widgetList<SceneCard>(find.byType(SceneCard, skipOffstage: false))
          .map((c) => c.scene.id)
          .toSet();
      scroll.jumpTo(scroll.position.maxScrollExtent * 0.5);
      await tester.pump();
      final after = tester
          .widgetList<SceneCard>(find.byType(SceneCard, skipOffstage: false))
          .map((c) => c.scene.id)
          .toSet();
      expect(after.any((id) => !before.contains(id)), isTrue);
      expect(
        find.byType(SceneCard, skipOffstage: false).evaluate().length,
        lessThan(50),
      );
    });
  });

  group('SearchScreen', () {
    late _FakeApi api;
    late GoRouter router;

    Future<void> pumpSearch(
      WidgetTester tester, {
      Size size = const Size(360, 640),
    }) async {
      tester.view.reset();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      api = _FakeApi();
      router = GoRouter(
        initialLocation: '/search',
        routes: [
          GoRoute(path: '/search', builder: (_, _) => const SearchScreen()),
          GoRoute(
            path: '/scenes/:id',
            builder: (_, state) {
              final scene = state.extra as Scene?;
              return Scaffold(
                appBar: AppBar(title: Text('详情 ${state.pathParameters['id']}')),
                body: Text(scene?.title ?? '无数据'),
              );
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeServerSessionProvider.overrideWithValue(_session()),
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(_EmptyDirectory.new),
            scanProvider.overrideWith(_IdleScan.new),
          ],
          child: MaterialApp.router(
            theme: buildStashTheme(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> typeQuery(WidgetTester tester, String value) async {
      await tester.enterText(find.byType(TextField), value);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
    }

    testWidgets('loads first page lazily and paginates exactly once', (
      tester,
    ) async {
      api = _FakeApi()..total = 120;
      await pumpSearch(tester);
      api.total = 120;
      await typeQuery(tester, 'alpha');
      expect(api.calls.length, 1);
      expect(api.calls.single.page, 1);
      expect(api.calls.single.query, 'alpha');
      expect(find.text('找到 120 部视频'), findsOneWidget);
      expect(
        find.byType(SceneCard, skipOffstage: false).evaluate().length,
        lessThan(50),
      );

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(
        api.calls.where((c) => c.page == 2).length,
        1,
        reason: '触底分页只应请求一次第 2 页',
      );
      expect(api.calls.map((c) => c.page).toList(), [1, 2]);
      expect(api.calls.every((c) => c.query == 'alpha'), isTrue);
    });

    testWidgets('keeps results and scroll position after detail and back', (
      tester,
    ) async {
      await pumpSearch(tester);
      api.total = 120;
      await typeQuery(tester, 'alpha');
      expect(api.calls.length, 1);

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scrollable.position.jumpTo(420);
      await tester.pump();
      final offsetBefore = scrollable.position.pixels;
      final callsBefore = api.calls.length;

      final card = find.byType(SceneCard).first;
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.textContaining('详情'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(SceneCard), findsWidgets);
      final scrollAfter = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(scrollAfter.position.pixels, closeTo(offsetBefore, 0.5));
      expect(api.calls.length, callsBefore);
      expect(api.calls.where((c) => c.page == 1).length, 1);
    });

    testWidgets('new query resets results and starts at page one', (
      tester,
    ) async {
      await pumpSearch(tester);
      api.total = 120;
      await typeQuery(tester, 'alpha');
      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(api.calls.map((c) => c.page).toList(), [1, 2]);

      api.total = 40;
      await typeQuery(tester, 'beta');
      final betaCalls = api.calls.where((c) => c.query == 'beta').toList();
      expect(betaCalls.length, 1);
      expect(betaCalls.single.page, 1);
      expect(find.text('找到 40 部视频'), findsOneWidget);
      final betaScroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(betaScroll.position.pixels, 0);
      final titles = tester
          .widgetList<SceneCard>(find.byType(SceneCard, skipOffstage: false))
          .map((c) => c.scene.title)
          .toList();
      expect(titles, isNotEmpty);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'beta',
      );
    });

    testWidgets('favorite toggle only rebuilds the matching favorite button', (
      tester,
    ) async {
      await pumpSearch(tester);
      api.total = 60;
      await typeQuery(tester, 'alpha');
      final cards = find.byType(SceneCard, skipOffstage: false);
      expect(cards.evaluate().length, greaterThan(2));

      final rebuiltCards = <Element>{};
      final rebuiltWidgets = <Widget>[];
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        rebuiltWidgets.add(element.widget);
        if (element.widget is SceneCard) rebuiltCards.add(element);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      final firstButton = find.descendant(
        of: cards.first,
        matching: find.byTooltip('收藏'),
      );
      await tester.tap(firstButton);
      await tester.pump();
      await tester.pump();

      expect(rebuiltCards, isEmpty);
      expect(
        find.descendant(of: cards.first, matching: find.byTooltip('取消收藏')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cards.at(1), matching: find.byTooltip('收藏')),
        findsOneWidget,
      );
      expect(rebuiltWidgets.whereType<SceneCard>(), isEmpty);
    });

    testWidgets('item 41 is reachable across pages with stable order', (
      tester,
    ) async {
      await pumpSearch(tester);
      api.total = 120;
      await typeQuery(tester, 'alpha');
      expect(api.calls.map((c) => c.page).toList(), [1]);

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(api.calls.map((c) => c.page).toList(), [1, 2]);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SearchScreen)),
      );
      await container.read(searchControllerProvider('alpha').notifier).loadMore();
      await tester.pump();
      final state = container
          .read(searchControllerProvider('alpha'))
          .requireValue!;
      expect(state.page, 3);
      expect(state.items.length, 90);
      expect(state.items.map((s) => s.id).take(45), [
        for (var i = 0; i < 45; i++) '$i',
      ]);
      expect(api.calls.map((c) => c.page).toList(), [1, 2, 3]);
      expect(api.calls.every((c) => c.query == 'alpha'), isTrue);
    });

    testWidgets('clearing during debounce produces no request', (tester) async {
      await pumpSearch(tester);
      api.total = 30;
      await typeQuery(tester, 'alpha');
      expect(api.calls.length, 1);
      await tester.enterText(find.byType(TextField), 'gamma');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('清除'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(api.calls.length, 1);
      expect(api.calls.any((c) => c.query == 'gamma'), isFalse);
      expect(find.text('搜索媒体库'), findsOneWidget);
    });
  });
}
