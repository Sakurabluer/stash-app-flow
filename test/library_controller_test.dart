import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _SceneCall {
  _SceneCall({
    required this.page,
    required this.sort,
    required this.direction,
  });
  final int page;
  final String sort;
  final String direction;
  final completer = Completer<ScenePage>();
}

class _FakeApi extends StashApiClient {
  _FakeApi(this.serverId) : super(baseUrl: 'http://$serverId.test', apiKey: 'test');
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
    final call = _SceneCall(page: page, sort: sort, direction: direction);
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

ScenePage _page(List<String> ids, {int? total}) => ScenePage(
  items: ids.map(_scene).toList(),
  total: total ?? ids.length,
);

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

void main() {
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


  test('late success from an old sort does not overwrite the new sort', () async {
    final sub = container.listen(libraryProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    apiA.calls.first.completer.complete(_page(['1', '2'], total: 4));
    await _flush();

    final controller = container.read(libraryProvider.notifier);
    final oldSort = controller.changeSort('title', 'ASC');
    await _flush();
    final lateCall = apiA.calls.last;

    final newSort = controller.changeSort('rating', 'DESC');
    await _flush();
    final currentCall = apiA.calls.last;
    currentCall.completer.complete(_page(['9'], total: 1));
    await newSort;
    await _flush();

    expect(container.read(libraryProvider).requireValue.items.single.id, '9');
    expect(container.read(libraryProvider).requireValue.sort, 'rating');

    lateCall.completer.complete(_page(['1', '2', '3'], total: 100));
    await oldSort;
    await _flush();

    final state = container.read(libraryProvider).requireValue;
    expect(state.items.map((s) => s.id), ['9']);
    expect(state.sort, 'rating');
    expect(state.direction, 'DESC');
    expect(state.total, 1);
    expect(state.page, 1);
    expect(state.isLoadingMore, isFalse);
  });

  test('late failure from an old sort does not replace the new sort with an error', () async {
    final sub = container.listen(libraryProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    apiA.calls.first.completer.complete(_page(['1', '2'], total: 4));
    await _flush();

    final controller = container.read(libraryProvider.notifier);
    final oldSort = controller.changeSort('title', 'ASC');
    await _flush();
    final lateCall = apiA.calls.last;

    final newSort = controller.changeSort('rating', 'DESC');
    await _flush();
    final currentCall = apiA.calls.last;
    currentCall.completer.complete(_page(['9'], total: 1));
    await newSort;
    await _flush();

    lateCall.completer.completeError(StateError('stale timeout'));
    await oldSort;
    await _flush();

    final state = container.read(libraryProvider);
    expect(state.hasError, isFalse);
    expect(state.requireValue.items.single.id, '9');
    expect(state.requireValue.sort, 'rating');
  });

  test('late success or failure from a previous server does not overwrite the new server', () async {
    final sub = container.listen(libraryProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    apiA.calls.first.completer.complete(_page(['1', '2'], total: 4));
    await _flush();

    final loadMore = container.read(libraryProvider.notifier).loadMore();
    await _flush();
    final staleSuccess = apiA.calls.last;

    container.read(session.notifier).state = _session('b');
    await _flush();
    expect(apiB.calls, hasLength(1));
    apiB.calls.first.completer.complete(_page(['b1'], total: 1));
    await _flush();

    expect(container.read(libraryProvider).requireValue.items.single.id, 'b1');

    staleSuccess.completer.complete(_page(['1', '2', '3'], total: 4));
    await loadMore;
    await _flush();

    var state = container.read(libraryProvider).requireValue;
    expect(state.items.map((s) => s.id), ['b1']);
    expect(state.total, 1);
    expect(state.page, 1);
    expect(state.isLoadingMore, isFalse);

    // A stale failure after switching server must also be ignored.
    final loadMoreB = container.read(libraryProvider.notifier).loadMore();
    expect(apiB.calls, hasLength(1)); // b1 < total? total=1 so no load more
    await loadMoreB;
    await _flush();
    expect(container.read(libraryProvider).requireValue.items.single.id, 'b1');

    // Now prove failure path with a server that has more pages.
    container.read(session.notifier).state = _session('a');
    await _flush();
    final freshCall = apiA.calls.last;
    freshCall.completer.complete(_page(['1', '2'], total: 4));
    await _flush();
    final staleFailure = container.read(libraryProvider.notifier).changeSort('title', 'ASC');
    await _flush();
    final staleCall = apiA.calls.last;

    container.read(session.notifier).state = _session('b');
    await _flush();
    expect(apiB.calls, hasLength(2));
    apiB.calls.last.completer.complete(_page(['b2'], total: 1));
    await _flush();
    staleCall.completer.completeError(StateError('stale error'));
    await staleFailure;
    await _flush();

    state = container.read(libraryProvider).requireValue;
    expect(state.items.map((s) => s.id), ['b2']);
    expect(container.read(libraryProvider).hasError, isFalse);
  });

  test('loadMore failure keeps items and page, retry appends without duplicates', () async {
    final sub = container.listen(libraryProvider, (_, _) {});
    addTearDown(sub.close);
    await _flush();
    apiA.calls.first.completer.complete(_page(['1', '2'], total: 4));
    await _flush();

    final controller = container.read(libraryProvider.notifier);
    final failedLoadMore = controller.loadMore();
    await _flush();
    expect(apiA.calls.last.page, 2);
    apiA.calls.last.completer.completeError(StateError('offline'));
    await failedLoadMore;
    await _flush();

    var state = container.read(libraryProvider).requireValue;
    expect(state.items.map((s) => s.id), ['1', '2']);
    expect(state.page, 1);
    expect(state.isLoadingMore, isFalse);
    expect(state.loadMoreError, isNotNull);

    final retry = controller.loadMore();
    await _flush();
    expect(apiA.calls.last.page, 2);
    // Simulate an overlapping boundary item; cache must not duplicate it.
    apiA.calls.last.completer.complete(_page(['2', '3', '4'], total: 4));
    await retry;
    await _flush();

    state = container.read(libraryProvider).requireValue;
    expect(state.items.map((s) => s.id), ['1', '2', '3', '4']);
    expect(state.page, 2);
    expect(state.total, 4);
    expect(state.isLoadingMore, isFalse);
    expect(state.loadMoreError, isNull);
    expect(state.hasMore, isFalse);
  });
}
