import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/favorites/favorites_screen.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';
import 'package:stash_mobile/shared/widgets/scene_widgets.dart';

class _FavoritesController extends FavoritesController {
  _FavoritesController(this.ids);
  final Set<String> ids;

  @override
  Future<Set<String>> build() async => ids;
}

class _Api extends StashApiClient {
  _Api(this.serverId) : super(baseUrl: 'http://$serverId.test', apiKey: 'test-only');
  final String serverId;
  final requests = <List<String>>[];
  final failingRequests = <int>{};
  final gates = <int, Completer<void>>{};
  final missingIds = <String>{};

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    requests.add(List.of(ids));
    final call = requests.length;
    final gate = gates[call];
    if (gate != null) await gate.future;
    if (failingRequests.contains(call)) {
      throw const StashApiException('offline');
    }
    return [
      for (final id in ids.where((id) => !missingIds.contains(id)))
        Scene.fromJson({
          'id': id,
          'title': '场景 $id',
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

Future<void> _flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

List<String> _ids(int count) => [for (var i = 1; i <= count; i++) 'id$i'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  ProviderContainer containerFor({
    required _Api api,
    required Set<String> ids,
  }) => ProviderContainer(
    overrides: [
      activeServerSessionProvider.overrideWith((ref) => _session(api.serverId)),
      stashApiProvider.overrideWith((ref) => api),
      favoritesProvider.overrideWith(() => _FavoritesController(ids)),
    ],
  );

  test('loads more than 50 favorites in batches of 30', () async {
    final api = _Api('a');
    final container = containerFor(api: api, ids: _ids(75).toSet());
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);

    await _flush();
    var state = container.read(favoriteScenesProvider).requireValue;
    expect(api.requests, hasLength(1));
    expect(api.requests.single, hasLength(30));
    expect(state.items.map((s) => s.id), _ids(30));
    expect(state.pendingIds, _ids(75).skip(30));
    expect(state.hasMore, isTrue);

    final controller = container.read(favoriteScenesProvider.notifier);
    await controller.loadMore();
    state = container.read(favoriteScenesProvider).requireValue;
    expect(api.requests.last, hasLength(30));
    expect(state.items.map((s) => s.id), _ids(60));
    expect(state.pendingIds, _ids(75).skip(60));

    await controller.loadMore();
    state = container.read(favoriteScenesProvider).requireValue;
    expect(api.requests.last, hasLength(15));
    expect(state.items.map((s) => s.id), _ids(75));
    expect(state.hasMore, isFalse);
  });

  test('deleted scene ids do not block later batches', () async {
    final api = _Api('a')..missingIds.add('gone');
    final container = containerFor(
      api: api,
      ids: {'gone', ..._ids(35)},
    );
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();

    final controller = container.read(favoriteScenesProvider.notifier);
    await controller.loadMore();
    await _flush();
    final state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), _ids(35));
    expect(state.hasMore, isFalse);
  });

  test('later batch failure keeps loaded batches and retry requests the same batch', () async {
    final api = _Api('a')..failingRequests.add(2);
    final container = containerFor(api: api, ids: _ids(75).toSet());
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();

    final controller = container.read(favoriteScenesProvider.notifier);
    await controller.loadMore();
    await _flush();
    var state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), _ids(30));
    expect(state.loadMoreError, isNotNull);
    expect(state.pendingIds, _ids(75).skip(30));

    // Calling loadMore while an error is present does nothing.
    final callsBefore = api.requests.length;
    await controller.loadMore();
    expect(api.requests.length, callsBefore);

    await controller.retryLoadMore();
    await _flush();
    state = container.read(favoriteScenesProvider).requireValue;
    expect(api.requests.last, _ids(75).skip(30).take(30).toList());
    expect(state.items.map((s) => s.id), _ids(60));
    expect(state.loadMoreError, isNull);
  });

  test('first batch failure surfaces an error and retry reloads', () async {
    final api = _Api('a')..failingRequests.add(1);
    final container = containerFor(api: api, ids: _ids(40).toSet());
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();

    expect(container.read(favoriteScenesProvider).hasError, isTrue);
    await container.read(favoriteScenesProvider.notifier).retry();
    await _flush();
    final state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), _ids(30));
    expect(state.hasMore, isTrue);
  });

  test('switching servers isolates loaded favorites and ignores stale batches', () async {
    final apiA = _Api('a');
    final apiB = _Api('b');
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final favorites = StateProvider<Set<String>>((ref) => _ids(60).toSet());
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith(
          (ref) => ref.watch(session)?.id == 'b' ? apiB : apiA,
        ),
        favoritesProvider.overrideWith(
          () => _FavoritesOverride((ref) => ref.watch(favorites)),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    expect(container.read(favoriteScenesProvider).requireValue.items, hasLength(30));

    final gate = Completer<void>();
    apiA.gates[2] = gate;
    final pending = container.read(favoriteScenesProvider.notifier).loadMore();
    await _flush();
    expect(apiA.requests, hasLength(2));

    container.read(session.notifier).state = _session('b');
    container.read(favorites.notifier).state = {'b1'};
    await _flush();
    await _flush();
    var state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), ['b1']);
    expect(state.pendingIds, isEmpty);

    gate.complete();
    await pending;
    await _flush();
    state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), ['b1']);
    expect(state.pendingIds, isEmpty);
  });

  test('toggling a favorite removes it and only requests the new id', () async {
    final api = _Api('a');
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final favorites = StateProvider<Set<String>>((ref) => {'id1', 'id2'});
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
        stashApiProvider.overrideWith((ref) => api),
        favoritesProvider.overrideWith(
          () => _FavoritesOverride((ref) => ref.watch(favorites)),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    expect(api.requests, hasLength(1));
    expect(container.read(favoriteScenesProvider).requireValue.items, hasLength(2));

    container.read(favorites.notifier).state = {'id2', 'id3'};
    await _flush();
    await _flush();
    final state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), ['id2', 'id3']);
    expect(api.requests.last, ['id3']);
    expect(api.requests, hasLength(2));
  });

  test('refresh failure keeps loaded batches and reports a partial error', () async {
    final api = _Api('a');
    final container = containerFor(api: api, ids: _ids(75).toSet());
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();

    final controller = container.read(favoriteScenesProvider.notifier);
    await controller.loadMore();
    await _flush();
    expect(
      container.read(favoriteScenesProvider).requireValue.items,
      hasLength(60),
    );

    // The next refresh (scan completed) fails on the second batch.
    api.failingRequests.add(api.requests.length + 2);
    container.invalidate(favoriteScenesProvider);
    await _flush();
    await _flush();
    var state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), _ids(60));
    expect(state.loadMoreError, isNotNull);
    expect(state.pendingIds, _ids(75).skip(60));

    // Retrying reloads the failed refresh batch without losing items.
    api.failingRequests.clear();
    container.invalidate(favoriteScenesProvider);
    await _flush();
    await _flush();
    state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), _ids(60));
    expect(state.loadMoreError, isNull);
  });

  test('favorites whose scenes were all deleted are not shown as empty favorites', () async {
    final api = _Api('a')..missingIds.add('gone');
    final container = containerFor(api: api, ids: {'gone'});
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();

    var state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items, isEmpty);
    expect(state.totalIds, 1);
    expect(state.hasMore, isFalse);

    // When the scene reappears, a refresh picks it up again.
    api.missingIds.clear();
    container.invalidate(favoriteScenesProvider);
    await _flush();
    await _flush();
    state = container.read(favoriteScenesProvider).requireValue;
    expect(state.items.map((s) => s.id), ['gone']);
  });

  test('retry keeps the error state without throwing when the server stays offline', () async {
    final api = _Api('a')
      ..failingRequests.add(1)
      ..failingRequests.add(2);
    final container = containerFor(api: api, ids: _ids(10).toSet());
    addTearDown(container.dispose);
    final sub = container.listen(favoriteScenesProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();

    await container.read(favoriteScenesProvider.notifier).retry();
    await _flush();
    expect(container.read(favoriteScenesProvider).hasError, isTrue);
  });

  testWidgets('favorites screen loads next batch on demand', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _Api('a');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => _session('a')),
          stashApiProvider.overrideWith((ref) => api),
          favoritesProvider.overrideWith(
            () => _FavoritesController(_ids(40).toSet()),
          ),
        ],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: const FavoritesScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(SceneCard, skipOffstage: false), findsWidgets);
    expect(api.requests, hasLength(1));
    expect(api.requests.single, hasLength(30));

    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(api.requests, hasLength(2));
    expect(api.requests.last, _ids(40).skip(30).toList());
    expect(find.text('加载更多'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _FavoritesOverride extends FavoritesController {
  _FavoritesOverride(this.readIds);
  final Set<String> Function(Ref ref) readIds;

  @override
  Future<Set<String>> build() async => readIds(ref);
}
