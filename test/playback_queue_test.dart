import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/features/player/playback_queue.dart';
import 'package:stash_mobile/shared/models/scene.dart';

Scene _scene(String id) => Scene.fromJson({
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
});

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  final requests = <List<String>>[];
  final Set<String> missing = {};
  Object? error;
  Completer<void>? gate;

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    requests.add(List.of(ids));
    final pending = gate;
    if (pending != null) await pending.future;
    final failure = error;
    if (failure != null) throw failure;
    return [
      for (final id in ids)
        if (!missing.contains(id)) _scene(id),
    ];
  }
}

PlaybackQueueSpec _spec(
  _FakeApi api, {
  List<String>? ids,
  int initialIndex = 0,
  Map<String, Scene> cache = const {},
}) {
  final list = ids ?? List.generate(30, (i) => 'v${i + 1}');
  return PlaybackQueueSpec(
    serverId: 's1',
    ids: list,
    initialIndex: initialIndex,
    initialScene: cache[list[initialIndex]] ?? _scene(list[initialIndex]),
    initialCache: cache,
  );
}

void main() {
  test('uses cache before network and walks sequence', () async {
    final api = _FakeApi();
    final spec = _spec(
      api,
      cache: {'v2': _scene('v2')},
    );
    final controller = PlaybackQueueController(api: api, spec: spec);
    expect(controller.currentScene.id, 'v1');
    expect(controller.hasPrevious, isFalse);
    expect(controller.hasNext, isTrue);
    final next = await controller.next();
    expect(next!.id, 'v2');
    expect(api.requests, isEmpty);
    expect(controller.hasPrevious, isTrue);
    controller.dispose();
  });

  test('loads only adjacent batch and crosses batches', () async {
    final api = _FakeApi();
    final spec = _spec(api, initialIndex: 0);
    final controller = PlaybackQueueController(api: api, spec: spec);
    await controller.next();
    expect(api.requests.single, [
      for (var i = 2; i <= 11; i++) 'v$i',
    ]);
    // Cached v3..v11 need no request.
    for (var i = 0; i < 9; i++) {
      await controller.next();
    }
    expect(controller.currentScene.id, 'v11');
    expect(api.requests.length, 1);
    await controller.next();
    expect(controller.currentScene.id, 'v12');
    expect(api.requests.length, 2);
    expect(api.requests.last, [for (var i = 12; i <= 21; i++) 'v$i']);
    controller.dispose();
  });

  test('previous requests batch ending at target', () async {
    final api = _FakeApi();
    final spec = _spec(api, initialIndex: 15);
    final controller = PlaybackQueueController(api: api, spec: spec);
    await controller.previous();
    expect(controller.currentScene.id, 'v15');
    expect(api.requests.single, [for (var i = 6; i <= 15; i++) 'v$i']);
    await controller.previous();
    expect(controller.currentScene.id, 'v14');
    expect(api.requests.length, 1);
    controller.dispose();
  });

  test('skips deleted ids returned as missing', () async {
    final api = _FakeApi()
      ..missing.addAll(['v2', 'v3']);
    final spec = _spec(api, initialIndex: 0);
    final controller = PlaybackQueueController(api: api, spec: spec);
    final next = await controller.next();
    expect(next!.id, 'v4');
    expect(controller.currentIndex, 3);
    controller.dispose();
  });

  test('failure keeps current scene and supports retry', () async {
    final api = _FakeApi()..error = const StashApiException('offline');
    final spec = _spec(api, initialIndex: 0);
    final controller = PlaybackQueueController(api: api, spec: spec);
    final next = await controller.next();
    expect(next, isNull);
    expect(controller.currentScene.id, 'v1');
    expect(controller.error, contains('offline'));
    expect(controller.loading, isFalse);
    api.error = null;
    await controller.retry();
    expect(controller.error, isNull);
    expect(controller.currentScene.id, 'v2');
    controller.dispose();
  });

  test('rapid switching discards stale responses', () async {
    final api = _FakeApi();
    final spec = _spec(api, initialIndex: 0);
    final controller = PlaybackQueueController(api: api, spec: spec);
    final firstGate = Completer<void>();
    api.gate = firstGate;
    final first = controller.next();
    final second = controller.next();
    expect(controller.loading, isTrue);
    // Complete only after second started; both share same gate; release it.
    firstGate.complete();
    api.gate = null;
    final results = await Future.wait([first, second]);
    expect(results.whereType<Scene>().length, 1);
    expect(controller.currentScene.id, 'v2');
    expect(controller.currentIndex, 1);
    controller.dispose();
  });

  test('dispose and boundary isolation', () async {
    final api = _FakeApi();
    final spec = _spec(api, initialIndex: 0, ids: ['a', 'b']);
    final controller = PlaybackQueueController(api: api, spec: spec);
    final gate = Completer<void>();
    api.gate = gate;
    final pending = controller.next();
    controller.dispose();
    gate.complete();
    await pending;
    expect(controller.currentScene.id, 'a');
    expect(controller.loading, isFalse);
    await controller.next();
    expect(controller.currentScene.id, 'a');
    expect(controller.hasPrevious, isFalse);
    expect(controller.hasNext, isTrue);
    final last = PlaybackQueueController(
      api: api,
      spec: _spec(api, initialIndex: 1, ids: ['a', 'b']),
    );
    await last.next();
    expect(last.hasNext, isFalse);
    expect(last.currentScene.id, 'b');
    last.dispose();
  });

  test('exhausted missing scenes expose a friendly error and stop retrying', () async {
    final api = _FakeApi();
    api.missing.addAll([for (var i = 0; i < 120; i++) 'missing$i']);
    final spec = PlaybackQueueSpec(
      serverId: 'a',
      ids: [for (var i = 0; i < 120; i++) 'missing$i', 'last'],
      initialIndex: 0,
      initialScene: _scene('missing0'),
    );
    final controller = PlaybackQueueController(api: api, spec: spec);
    final result = await controller.next();
    expect(result, isNull);
    expect(controller.error, '队列中没有更多可播放的视频');
    expect(controller.hasNext, isFalse);
    final requests = api.requests.length;
    await controller.next();
    expect(api.requests.length, requests);
    controller.dispose();
  });
}
