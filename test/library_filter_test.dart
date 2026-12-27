import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/library/library_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _SceneCall {
  _SceneCall({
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
  _FakeApi(this.serverId)
    : super(baseUrl: 'http://$serverId.test', apiKey: 'test');
  final String serverId;
  final calls = <_SceneCall>[];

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
    final call = _SceneCall(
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

Scene _scene(String id) => Scene(
  id: id,
  title: 'scene-$id',
  fileName: 'scene-$id.mp4',
  filePath: '/media/$id.mp4',
  details: '',
  date: null,
  rating100: null,
  playCount: 0,
  resumeSeconds: 0,
  screenshotUrl: '',
  streamUrl: '',
  durationSeconds: 60,
  width: 1280,
  height: 720,
  sizeBytes: 1024,
  tags: const [],
);

ScenePage _page(List<String> ids, {int? total}) =>
    ScenePage(items: ids.map(_scene).toList(), total: total ?? ids.length);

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
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _IdleScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

void main() {
  group('librarySceneFilter', () {
    test('maps each filter to server-side SceneFilterType criteria', () {
      expect(librarySceneFilter(LibraryFilter.all), isNull);
      expect(librarySceneFilter(LibraryFilter.unwatched), {
        'play_count': {'value': 0, 'modifier': 'EQUALS'},
      });
      expect(librarySceneFilter(LibraryFilter.ultraHd), {
        'resolution': {'value': 'QUAD_HD', 'modifier': 'GREATER_THAN'},
      });
      expect(librarySceneFilter(LibraryFilter.long), {
        'duration': {'value': 3599, 'modifier': 'GREATER_THAN'},
      });
    });
  });

  group('LibraryController filter', () {
    late _FakeApi apiA;
    late _FakeApi apiB;
    late StateProvider<ServerSession?> session;
    late ProviderContainer container;

    setUp(() {
      apiA = _FakeApi('a');
      apiB = _FakeApi('b');
      session = StateProvider<ServerSession?>((ref) => _session('a'));
      container = ProviderContainer(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
          stashApiProvider.overrideWith(
            (ref) => ref.watch(session)?.id == 'b' ? apiB : apiA,
          ),
        ],
      );
    });

    tearDown(() => container.dispose());

    test(
      'changeFilter requeries from page one and keeps sort and direction',
      () async {
        final sub = container.listen(libraryProvider, (_, _) {});
        addTearDown(sub.close);
        await _flush();
        apiA.calls.first.completer.complete(_page(['1', '2'], total: 500));
        await _flush();

        final controller = container.read(libraryProvider.notifier);
        final sortFuture = controller.changeSort('title', 'ASC');
        await _flush();
        apiA.calls.last.completer.complete(_page(['a'], total: 10));
        await sortFuture;
        await _flush();

        final filterFuture = controller.changeFilter(LibraryFilter.unwatched);
        await _flush();
        final call = apiA.calls.last;
        expect(call.page, 1);
        expect(call.sort, 'title');
        expect(call.direction, 'ASC');
        expect(call.sceneFilter, librarySceneFilter(LibraryFilter.unwatched));

        call.completer.complete(_page(['9', '10'], total: 2));
        await filterFuture;
        await _flush();

        final state = container.read(libraryProvider).requireValue;
        expect(state.filter, LibraryFilter.unwatched);
        expect(state.items.map((s) => s.id), ['9', '10']);
        expect(state.total, 2);
        expect(state.sort, 'title');
        expect(state.direction, 'ASC');
      },
    );

    test('changeSort keeps the active server filter', () async {
      final sub = container.listen(libraryProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();
      apiA.calls.first.completer.complete(_page(['1'], total: 1));
      await _flush();

      final controller = container.read(libraryProvider.notifier);
      final filterFuture = controller.changeFilter(LibraryFilter.long);
      await _flush();
      apiA.calls.last.completer.complete(_page(['2'], total: 3));
      await filterFuture;
      await _flush();

      final sortFuture = controller.changeSort('rating', 'DESC');
      await _flush();
      final call = apiA.calls.last;
      expect(call.sceneFilter, librarySceneFilter(LibraryFilter.long));
      call.completer.complete(_page(['3'], total: 3));
      await sortFuture;
      await _flush();

      final state = container.read(libraryProvider).requireValue;
      expect(state.filter, LibraryFilter.long);
      expect(state.sort, 'rating');
      expect(state.direction, 'DESC');
    });

    test(
      'late response from an old filter does not overwrite the new filter',
      () async {
        final sub = container.listen(libraryProvider, (_, _) {});
        addTearDown(sub.close);
        await _flush();
        apiA.calls.first.completer.complete(_page(['1', '2'], total: 4));
        await _flush();

        final controller = container.read(libraryProvider.notifier);
        final oldFilter = controller.changeFilter(LibraryFilter.unwatched);
        await _flush();
        final staleCall = apiA.calls.last;

        final newFilter = controller.changeFilter(LibraryFilter.ultraHd);
        await _flush();
        final currentCall = apiA.calls.last;
        currentCall.completer.complete(_page(['9'], total: 1));
        await newFilter;
        await _flush();

        staleCall.completer.complete(_page(['1', '2', '3'], total: 100));
        await oldFilter;
        await _flush();

        var state = container.read(libraryProvider).requireValue;
        expect(state.filter, LibraryFilter.ultraHd);
        expect(state.items.map((s) => s.id), ['9']);
        expect(state.total, 1);

        final failureFilter = controller.changeFilter(LibraryFilter.long);
        await _flush();
        final staleFailure = apiA.calls.last;
        final latestFilter = controller.changeFilter(LibraryFilter.unwatched);
        await _flush();
        apiA.calls.last.completer.complete(_page(['7'], total: 1));
        await latestFilter;
        staleFailure.completer.completeError(StateError('stale filter'));
        await failureFilter;
        await _flush();

        state = container.read(libraryProvider).requireValue;
        expect(state.filter, LibraryFilter.unwatched);
        expect(state.items.map((s) => s.id), ['7']);
      },
    );

    test(
      'loadMore carries the filter and stale page responses are ignored',
      () async {
        final sub = container.listen(libraryProvider, (_, _) {});
        addTearDown(sub.close);
        await _flush();
        apiA.calls.first.completer.complete(_page(['1', '2'], total: 4));
        await _flush();

        final controller = container.read(libraryProvider.notifier);
        final filterFuture = controller.changeFilter(LibraryFilter.ultraHd);
        await _flush();
        apiA.calls.last.completer.complete(_page(['4', '5'], total: 4));
        await filterFuture;
        await _flush();

        final loadMore = controller.loadMore();
        await _flush();
        final pageCall = apiA.calls.last;
        expect(pageCall.page, 2);
        expect(pageCall.sceneFilter, librarySceneFilter(LibraryFilter.ultraHd));
        pageCall.completer.complete(_page(['6', '7'], total: 4));
        await loadMore;
        await _flush();

        var state = container.read(libraryProvider).requireValue;
        expect(state.items.map((s) => s.id), ['4', '5', '6', '7']);
        expect(state.page, 2);
        expect(state.filter, LibraryFilter.ultraHd);

        // A page response started before switching filters must not leak in.
        final switchFuture = controller.changeFilter(LibraryFilter.long);
        await _flush();
        apiA.calls.last.completer.complete(_page(['8'], total: 2));
        await switchFuture;
        await _flush();

        final nextPage = controller.loadMore();
        await _flush();
        final stalePage = apiA.calls.last;
        final again = controller.changeFilter(LibraryFilter.all);
        await _flush();
        apiA.calls.last.completer.complete(_page(['1'], total: 1));
        await again;
        stalePage.completer.complete(_page(['99'], total: 2));
        await nextPage;
        await _flush();

        state = container.read(libraryProvider).requireValue;
        expect(state.filter, LibraryFilter.all);
        expect(state.items.map((s) => s.id), ['1']);
      },
    );

    test(
      'switching servers resets filter and ignores old server filter responses',
      () async {
        final sub = container.listen(libraryProvider, (_, _) {});
        addTearDown(sub.close);
        await _flush();
        apiA.calls.first.completer.complete(_page(['1'], total: 1));
        await _flush();

        final controller = container.read(libraryProvider.notifier);
        final pending = controller.changeFilter(LibraryFilter.unwatched);
        await _flush();
        final stale = apiA.calls.last;

        container.read(session.notifier).state = _session('b');
        await _flush();
        expect(apiB.calls, hasLength(1));
        expect(apiB.calls.first.sceneFilter, isNull);
        apiB.calls.first.completer.complete(_page(['b1'], total: 1));
        await _flush();

        var state = container.read(libraryProvider).requireValue;
        expect(state.filter, LibraryFilter.all);
        expect(state.items.single.id, 'b1');

        stale.completer.complete(_page(['a9'], total: 9));
        await pending;
        await _flush();

        state = container.read(libraryProvider).requireValue;
        expect(state.filter, LibraryFilter.all);
        expect(state.items.single.id, 'b1');
        expect(state.total, 1);
      },
    );

    test('refresh keeps the active filter', () async {
      final sub = container.listen(libraryProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();
      apiA.calls.first.completer.complete(_page(['1'], total: 1));
      await _flush();

      final controller = container.read(libraryProvider.notifier);
      final filterFuture = controller.changeFilter(LibraryFilter.long);
      await _flush();
      apiA.calls.last.completer.complete(_page(['2'], total: 3));
      await filterFuture;
      await _flush();

      final refresh = controller.refresh();
      await _flush();
      final call = apiA.calls.last;
      expect(call.page, 1);
      expect(call.sceneFilter, librarySceneFilter(LibraryFilter.long));
      call.completer.complete(_page(['2'], total: 4));
      await refresh;
      await _flush();

      final state = container.read(libraryProvider).requireValue;
      expect(state.filter, LibraryFilter.long);
      expect(state.total, 4);
    });
  });

  group('LibraryScreen server filter', () {
    setUp(() {
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('failed filter change offers a retry that keeps the filter', (
      tester,
    ) async {
      final api = _FakeApi('a');
      final session = StateProvider<ServerSession?>((ref) => _session('a'));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeServerSessionProvider.overrideWith(
              (ref) => ref.watch(session),
            ),
            stashApiProvider.overrideWith((ref) => api),
            scanProvider.overrideWith(_IdleScan.new),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pump();
      api.calls.first.completer.complete(_page(['1'], total: 120));
      await tester.pump();
      await tester.pump();

      await tester.tap(find.widgetWithText(ChoiceChip, '未观看'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      api.calls.last.completer.completeError(StateError('offline'));
      await tester.pump();
      await tester.pump();
      expect(find.text('媒体库加载失败'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pump();
      final retryCall = api.calls.last;
      expect(retryCall.page, 1);
      expect(
        retryCall.sceneFilter,
        librarySceneFilter(LibraryFilter.unwatched),
      );
      retryCall.completer.complete(_page(['7'], total: 3));
      await tester.pump();
      await tester.pump();
      expect(find.text('3 部视频'), findsOneWidget);
      expect(find.text('未观看 · 添加时间 · 降序'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'shows server-filtered results and total without local filtering',
      (tester) async {
        final api = _FakeApi('a');
        final session = StateProvider<ServerSession?>((ref) => _session('a'));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeServerSessionProvider.overrideWith(
                (ref) => ref.watch(session),
              ),
              stashApiProvider.overrideWith((ref) => api),
              scanProvider.overrideWith(_IdleScan.new),
            ],
            child: MaterialApp(
              theme: buildStashTheme(),
              home: const LibraryScreen(),
            ),
          ),
        );
        await tester.pump();
        api.calls.first.completer.complete(_page(['1'], total: 120));
        await tester.pump();
        await tester.pump();

        expect(find.text('120 部视频'), findsOneWidget);

        expect(find.widgetWithText(ChoiceChip, '不限'), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '不限'))
              .selected,
          isTrue,
        );
        await tester.tap(find.widgetWithText(ChoiceChip, '未观看'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(api.calls, hasLength(2));
        final call = api.calls.last;
        expect(call.page, 1);
        expect(call.sceneFilter, librarySceneFilter(LibraryFilter.unwatched));

        call.completer.complete(_page(['7'], total: 3));
        await tester.pump();
        await tester.pump();

        expect(find.text('3 部视频'), findsOneWidget);
        expect(find.text('未观看 · 添加时间 · 降序'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
