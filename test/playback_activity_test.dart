import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/features/player/playback_activity.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  final activityCalls = <Map<String, dynamic>>[];
  final playCalls = <String>[];
  Completer<bool>? gate;
  Object? activityError;
  Object? playError;
  int active = 0;
  int maxActive = 0;

  @override
  Future<bool> saveSceneActivity({
    required String id,
    required double resumeTime,
    required double playDuration,
  }) async {
    active++;
    maxActive = active > maxActive ? active : maxActive;
    activityCalls.add({
      'id': id,
      'resumeTime': resumeTime,
      'playDuration': playDuration,
    });
    try {
      final pending = gate;
      if (pending != null) await pending.future;
      final error = activityError;
      if (error != null) throw error;
      return true;
    } finally {
      active--;
    }
  }

  @override
  Future<int> addScenePlay(String id) async {
    playCalls.add(id);
    final error = playError;
    if (error != null) throw error;
    return 1;
  }
}

void main() {
  test('accumulates wall-clock playback only while playing', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 10),
    );
    tracker.update(
      initialized: false,
      playing: false,
      position: Duration.zero,
    );
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 2),
    );
    now = now.add(const Duration(seconds: 3));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 5),
    );
    // Paused time does not count.
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 5),
    );
    now = now.add(const Duration(seconds: 30));
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 5),
    );
    await tracker.flush();
    expect(api.activityCalls.single['playDuration'], closeTo(3, 0.001));
    expect(api.activityCalls.single['resumeTime'], closeTo(5, 0.001));
    await tracker.dispose();
  });

  test('delta is capped at five seconds per update', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 100),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 60));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 60),
    );
    await tracker.flush();
    expect(api.activityCalls.single['playDuration'], closeTo(5, 0.001));
    await tracker.dispose();
  });

  test('auto flushes after interval and flushes on pause', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 10),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    for (var i = 0; i < 5; i++) {
      now = now.add(const Duration(seconds: 5));
      tracker.update(
        initialized: true,
        playing: true,
        position: Duration(seconds: (i + 1) * 5),
      );
      await Future<void>.delayed(Duration.zero);
    }
    expect(api.activityCalls.length, 2);
    expect(api.activityCalls[0]['playDuration'], closeTo(10, 0.001));
    now = now.add(const Duration(seconds: 2));
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 27),
    );
    await Future<void>.delayed(Duration.zero);
    expect(api.activityCalls.length, 3);
    expect(api.activityCalls[2]['playDuration'], closeTo(7, 0.001));
    await tracker.dispose();
  });

  test('seek updates resume without adding play time', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 2));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 80),
    );
    await tracker.flush();
    expect(api.activityCalls.single['playDuration'], closeTo(2, 0.001));
    expect(api.activityCalls.single['resumeTime'], closeTo(80, 0.001));
    await tracker.dispose();
  });

  test('completion sets resume to zero and only flushes once', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 100),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 4));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 4),
    );
    now = now.add(const Duration(seconds: 2));
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 6),
      completed: true,
    );
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 6),
      completed: true,
    );
    await tracker.flush();
    expect(api.activityCalls.length, 1);
    expect(api.activityCalls.single['resumeTime'], 0);
    expect(api.activityCalls.single['playDuration'], closeTo(6, 0.001));
    await tracker.dispose();
    expect(api.activityCalls.length, 1);
  });

  test('serializes in-flight requests and handles failure classes', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 5),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 5));
    api.gate = Completer<bool>();
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 5),
    );
    await Future<void>.delayed(Duration.zero);
    expect(api.activityCalls.length, 1);
    expect(api.maxActive, 1);
    // Second flush waits for the in-flight one.
    now = now.add(const Duration(seconds: 5));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 10),
    );
    await Future<void>.delayed(Duration.zero);
    expect(api.activityCalls.length, 1);
    expect(api.maxActive, 1);
    api.gate!.complete(true);
    api.gate = null;
    await tracker.flush();
    expect(api.activityCalls.length, 2);
    expect(api.activityCalls[0]['playDuration'], closeTo(5, 0.001));
    expect(api.activityCalls[1]['playDuration'], closeTo(5, 0.001));
    expect(api.maxActive, 1);

    // requestMayHaveSucceeded drops the increment but keeps latest resume.
    api.activityError = const StashApiException(
      'timeout',
      requestMayHaveSucceeded: true,
    );
    now = now.add(const Duration(seconds: 3));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 13),
    );
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 13),
    );
    await Future<void>.delayed(Duration.zero);
    await tracker.flush();
    expect(api.activityCalls.length, greaterThanOrEqualTo(3));
    expect(api.activityCalls[2]['playDuration'], closeTo(3, 0.001));
    // Increment was dropped; retries only carry the latest resume.
    for (final call in api.activityCalls.skip(3)) {
      expect(call['playDuration'], 0);
      expect(call['resumeTime'], closeTo(13, 0.001));
    }
    api.activityError = null;
    await tracker.flush();
    expect(api.activityCalls.last['playDuration'], 0);
    expect(api.activityCalls.last['resumeTime'], closeTo(13, 0.001));
    await tracker.dispose();
  });

  test('definite failure retains increment for the next flush', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 10),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 4));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 4),
    );
    api.activityError = const StashApiException('offline');
    await tracker.flush();
    expect(api.activityCalls.single['playDuration'], closeTo(4, 0.001));
    api.activityError = null;
    await tracker.flush();
    expect(api.activityCalls.length, 2);
    expect(api.activityCalls.last['playDuration'], closeTo(4, 0.001));
    await tracker.dispose();
  });

  test('never initialized or played sends no requests on dispose', () async {
    final api = _FakeApi();
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
    );
    tracker.update(
      initialized: false,
      playing: true,
      position: const Duration(seconds: 5),
    );
    tracker.update(
      initialized: true,
      playing: false,
      position: const Duration(seconds: 5),
    );
    await tracker.dispose();
    expect(api.activityCalls, isEmpty);
    expect(api.playCalls, isEmpty);
  });

  test('records play count once after threshold and ignores failure', () async {
    final api = _FakeApi()..playError = StateError('offline');
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      playCountThreshold: const Duration(seconds: 5),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 3));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 3),
    );
    await Future<void>.delayed(Duration.zero);
    expect(api.playCalls, isEmpty);
    now = now.add(const Duration(seconds: 3));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 6),
    );
    await Future<void>.delayed(Duration.zero);
    expect(api.playCalls, ['v1']);
    now = now.add(const Duration(seconds: 6));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 12),
    );
    await Future<void>.delayed(Duration.zero);
    expect(api.playCalls, ['v1']);
    await tracker.dispose();
  });

  test('dispose fires final fire-and-forget flush and ignores late errors', () async {
    final api = _FakeApi();
    var now = DateTime(2026);
    final tracker = PlaybackActivityTracker(
      api: api,
      serverId: 's1',
      sceneId: 'v1',
      durationSeconds: 120,
      now: () => now,
      flushInterval: const Duration(seconds: 100),
    );
    tracker.update(initialized: true, playing: true, position: Duration.zero);
    now = now.add(const Duration(seconds: 4));
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 4),
    );
    api.activityError = StateError('late');
    await tracker.dispose();
    expect(api.activityCalls.length, 1);
    // Updates after dispose are ignored.
    tracker.update(
      initialized: true,
      playing: true,
      position: const Duration(seconds: 9),
    );
    await tracker.flush();
    expect(api.activityCalls.length, 1);
  });
}
