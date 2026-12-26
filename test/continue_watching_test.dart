import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/home/home_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';
import 'package:stash_mobile/shared/widgets/scene_widgets.dart';

class _Call {
  _Call({
    required this.page,
    required this.perPage,
    required this.sort,
    required this.direction,
    required this.sceneFilter,
  });
  final int page;
  final int perPage;
  final String sort;
  final String direction;
  final Map<String, dynamic>? sceneFilter;
  final completer = Completer<ScenePage>();
}

class _FakeApi extends StashApiClient {
  _FakeApi(this.name) : super(baseUrl: 'http://$name.test', apiKey: 'test-only');
  final String name;
  final calls = <_Call>[];

  @override
  Future<ScenePage> findScenes({
    int page = 1,
    int perPage = 30,
    String? query,
    String sort = 'created_at',
    String direction = 'DESC',
    String? tagId,
    Map<String, dynamic>? sceneFilter,
  }) {
    final call = _Call(
      page: page,
      perPage: perPage,
      sort: sort,
      direction: direction,
      sceneFilter: sceneFilter,
    );
    calls.add(call);
    return call.completer.future;
  }
}

Scene _scene(
  String id, {
  double duration = 100,
  double resume = 0,
  String? lastPlayed,
}) => Scene.fromJson({
  'id': id,
  'title': '视频 $id',
  'resume_time': resume,
  'last_played_at': lastPlayed,
  'files': [
    {
      'basename': '$id.mp4',
      'path': '/media/$id.mp4',
      'duration': duration,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

ScenePage _page(List<Scene> items, {int? total}) =>
    ScenePage(items: items, total: total ?? items.length);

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

Future<void> _flush() async {
  for (var i = 0; i < 16; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _IdleScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  group('continueWatchingProvider', () {
    test('queries the whole library by last played and skips zero and finished progress', () async {
      final api = _FakeApi('a');
      final session = StateProvider<ServerSession?>((ref) => _session('a'));
      final container = ProviderContainer(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
          stashApiProvider.overrideWith((ref) => api),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(continueWatchingProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();

      expect(api.calls, hasLength(1));
      final call = api.calls.single;
      expect(call.page, 1);
      expect(call.sort, 'last_played_at');
      expect(call.direction, 'DESC');
      expect(call.sceneFilter, {
        'resume_time': {'value': 0, 'modifier': 'GREATER_THAN'},
      });

      final future = container.read(continueWatchingProvider.future);
      call.completer.complete(
        _page([
          _scene('zero', resume: 0),
          _scene('finished', duration: 100, resume: 100),
          _scene('done', duration: 100, resume: 120),
          _scene('ok1', duration: 100, resume: 30),
          _scene('ok2', duration: 100, resume: 50),
          _scene('ok1', duration: 100, resume: 30),
        ], total: 6),
      );
      final items = await future;
      expect(items.map((s) => s.id), ['ok1', 'ok2']);
      expect(api.calls, hasLength(1));
    });

    test('pages until ten unfinished items or the server is exhausted', () async {
      final api = _FakeApi('a');
      final session = StateProvider<ServerSession?>((ref) => _session('a'));
      final container = ProviderContainer(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
          stashApiProvider.overrideWith((ref) => api),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(continueWatchingProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();

      final future = container.read(continueWatchingProvider.future);
      final page1 = [
        for (var i = 0; i < 18; i++)
          _scene('f$i', duration: 100, resume: 100),
        _scene('a1', duration: 100, resume: 40),
        _scene('a2', duration: 100, resume: 40),
      ];
      api.calls.single.completer.complete(_page(page1, total: 60));
      await _flush();
      expect(api.calls, hasLength(2));
      expect(api.calls.last.page, 2);
      expect(api.calls.last.sceneFilter, api.calls.first.sceneFilter);

      api.calls.last.completer.complete(
        _page([
          for (var i = 0; i < 20; i++)
            _scene('g$i', duration: 100, resume: 100),
        ], total: 60),
      );
      await _flush();
      expect(api.calls, hasLength(3));
      api.calls.last.completer.complete(
        _page([
          for (var i = 0; i < 8; i++)
            _scene('b$i', duration: 100, resume: 10),
        ], total: 60),
      );

      final items = await future;
      expect(items.map((s) => s.id), [
        'a1',
        'a2',
        for (var i = 0; i < 8; i++) 'b$i',
      ]);
      expect(api.calls, hasLength(3));
    });

    test('switching servers isolates results and ignores late old responses', () async {
      final apiA = _FakeApi('a');
      final apiB = _FakeApi('b');
      final session = StateProvider<ServerSession?>((ref) => _session('a'));
      final container = ProviderContainer(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
          stashApiProvider.overrideWith(
            (ref) => ref.watch(session)?.id == 'b' ? apiB : apiA,
          ),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(continueWatchingProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();
      final staleCall = apiA.calls.single;

      container.read(session.notifier).state = _session('b');
      await _flush();
      expect(apiB.calls, hasLength(1));
      apiB.calls.single.completer.complete(
        _page([_scene('b1', duration: 100, resume: 20)]),
      );
      await _flush();
      expect(
        container.read(continueWatchingProvider).requireValue.map((s) => s.id),
        ['b1'],
      );

      staleCall.completer.complete(
        _page([_scene('a1', duration: 100, resume: 20)]),
      );
      await _flush();
      expect(
        container.read(continueWatchingProvider).requireValue.map((s) => s.id),
        ['b1'],
      );

      container.read(session.notifier).state = _session('a');
      await _flush();
      expect(apiA.calls, hasLength(2));
      expect(apiA.calls.last.sceneFilter, {
        'resume_time': {'value': 0, 'modifier': 'GREATER_THAN'},
      });
      apiA.calls.last.completer.complete(
        _page([_scene('a2', duration: 100, resume: 30)]),
      );
      await _flush();
      expect(
        container.read(continueWatchingProvider).requireValue.map((s) => s.id),
        ['a2'],
      );
    });
  });

  test('switching servers stops remaining pages from the old server', () async {
    final apiA = _FakeApi('a');
    final apiB = _FakeApi('b');
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith(
          (ref) => ref.watch(session)?.id == 'b' ? apiB : apiA,
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(continueWatchingProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    final staleFirstPage = apiA.calls.single;

    container.read(session.notifier).state = _session('b');
    await _flush();
    expect(apiB.calls, hasLength(1));
    apiB.calls.single.completer.complete(
      _page([_scene('b1', duration: 100, resume: 20)]),
    );
    await _flush();

    // The old server's first page returns after the switch; the provider must
    // not request further pages from it.
    staleFirstPage.completer.complete(
      _page([
        for (var i = 0; i < 20; i++)
          _scene('f$i', duration: 100, resume: 100),
      ], total: 60),
    );
    await _flush();
    expect(apiA.calls, hasLength(1));
    expect(
      container.read(continueWatchingProvider).requireValue.map((s) => s.id),
      ['b1'],
    );
  });

  testWidgets('home shows continuing rail from the global provider, not recent scenes', (
    tester,
  ) async {
    final api = _FakeApi('a');
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
          stashApiProvider.overrideWith((ref) => api),
          scanProvider.overrideWith(_IdleScan.new),
          recentScenesProvider.overrideWith(
            (ref) async => _page([
              _scene('recent1', duration: 100, resume: 0),
              _scene('recent2', duration: 100, resume: 50),
            ]),
          ),
          recommendedScenesProvider.overrideWith(
            (ref) async => const ScenePage(items: [], total: 0),
          ),
          featuredSceneProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Only the continue-watching provider call is outstanding.
    expect(api.calls, hasLength(1));
    expect(api.calls.single.sceneFilter, {
      'resume_time': {'value': 0, 'modifier': 'GREATER_THAN'},
    });
    api.calls.single.completer.complete(
      _page([
        _scene('global1', duration: 100, resume: 40),
        _scene('global2', duration: 100, resume: 60),
      ]),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('最近未看完'), findsOneWidget);
    final progressCards = tester
        .widgetList<SceneCard>(find.byType(SceneCard))
        .where((card) => card.showProgress)
        .map((card) => card.scene.id)
        .toList();
    expect(progressCards, ['global1', 'global2']);
    expect(find.text('global1'), findsWidgets);
    expect(find.text('global2'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
