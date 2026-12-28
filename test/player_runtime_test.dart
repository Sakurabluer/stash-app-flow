import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/core/settings/app_settings.dart';
import 'package:stash_mobile/features/player/playback_queue.dart';
import 'package:stash_mobile/features/player/player_screen.dart';
import 'package:stash_mobile/features/player/player_timeline.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/models/scene_stream.dart';
import 'package:stash_mobile/shared/providers.dart';
// Tests need the platform interface to stand in for video_player's native side.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _FakePlayer {
  _FakePlayer(this.id, this.options);
  final int id;
  final VideoCreationOptions options;
  final events = StreamController<VideoEvent>.broadcast();
  Duration position = Duration.zero;
  int playCalls = 0;
  int pauseCalls = 0;
  int disposeCalls = 0;
  int seekCalls = 0;
  bool disposed = false;

  String? get uri => options.dataSource.uri;
}

class _FakeVideoPlatform extends VideoPlayerPlatform {
  int _nextId = 1;
  final players = <int, _FakePlayer>{};
  final created = <_FakePlayer>[];
  Completer<void>? initializeGate;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final player = _FakePlayer(_nextId++, options);
    players[player.id] = player;
    created.add(player);
    return player.id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      players[playerId]!.events.stream;

  Future<void> waitForInitialize() async {
    final gate = initializeGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> dispose(int playerId) async {
    final player = players[playerId];
    if (player == null) return;
    player.disposeCalls++;
    player.disposed = true;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {
    players[playerId]!.playCalls++;
  }

  @override
  Future<void> pause(int playerId) async {
    players[playerId]!.pauseCalls++;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    final player = players[playerId]!;
    player.seekCalls++;
    player.position = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      players[playerId]!.position;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.shrink();

  void emitInitialized(
    int playerId, {
    Duration duration = const Duration(seconds: 120),
  }) {
    players[playerId]!.events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: duration,
        size: const Size(1280, 720),
        rotationCorrection: 0,
      ),
    );
  }

  void emitError(int playerId, String message) {
    players[playerId]!.events.addError(
      PlatformException(code: 'video', message: message),
    );
  }

  void emitCompleted(int playerId, Duration duration) {
    final player = players[playerId]!;
    player.position = duration;
    player.events.add(VideoEvent(eventType: VideoEventType.completed));
  }

  void emitPlaying(int playerId, bool playing) {
    players[playerId]!.events.add(
      VideoEvent(
        eventType: VideoEventType.isPlayingStateUpdate,
        isPlaying: playing,
      ),
    );
  }
}

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');
  List<SceneStreamEndpoint> streams = const [];
  final activityCalls = <Map<String, dynamic>>[];
  final playCalls = <String>[];
  Map<String, Scene> scenes = const {};
  final scenesByIdsRequests = <List<String>>[];
  Object? scenesError;
  Completer<void>? scenesGate;
  Completer<void>? streamsGate;

  @override
  Future<List<SceneStreamEndpoint>> findSceneStreams(String id) async {
    final gate = streamsGate;
    if (gate != null) await gate.future;
    return streams;
  }

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    scenesByIdsRequests.add(List.of(ids));
    final gate = scenesGate;
    if (gate != null) await gate.future;
    final error = scenesError;
    if (error != null) throw error;
    return [
      for (final id in ids)
        if (scenes[id] != null) scenes[id]!,
    ];
  }

  @override
  Future<Scene?> findScene(String id) async => scenes[id];

  @override
  Future<bool> saveSceneActivity({
    required String id,
    required double resumeTime,
    required double playDuration,
  }) async {
    activityCalls.add({
      'id': id,
      'resumeTime': resumeTime,
      'playDuration': playDuration,
    });
    return true;
  }

  @override
  Future<int> addScenePlay(String id) async {
    playCalls.add(id);
    return 1;
  }
}

Scene _scene(
  String streamUrl, {
  String id = '1',
  String title = 'Sample',
  double duration = 120,
  double resumeSeconds = 0,
}) => Scene(
  id: id,
  title: title,
  fileName: '$id.mp4',
  filePath: '/media/$id.mp4',
  details: '',
  date: null,
  rating100: null,
  playCount: 0,
  resumeSeconds: resumeSeconds,
  screenshotUrl: '',
  streamUrl: streamUrl,
  durationSeconds: duration,
  width: 1280,
  height: 720,
  sizeBytes: 1024,
  tags: const [],
);

ServerSession _session({
  String id = 'a',
  String baseUrl = 'http://test.test',
}) => ServerSession(
  server: SavedServer(
    id: id,
    name: id,
    baseUrl: baseUrl,
    version: '0.31.1',
    sceneCount: 1,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

class _AutoPlay extends PlayerAutoPlayNextController {
  _AutoPlay(this.initial);
  final bool initial;

  @override
  bool build() => initial;

  @override
  Future<void> setEnabled(bool value) async {
    state = value;
  }
}

Widget _app(
  Scene scene,
  _FakeApi api, {
  PlaybackQueueSpec? queue,
  DateTime Function()? now,
  bool? autoPlayNext,
  StashApiClient Function(Ref ref)? apiFor,
}) => ProviderScope(
  overrides: [
    activeServerSessionProvider.overrideWith((ref) => _session()),
    stashApiProvider.overrideWith((ref) => apiFor?.call(ref) ?? api),
    if (autoPlayNext != null)
      playerAutoPlayNextProvider.overrideWith(() => _AutoPlay(autoPlayNext)),
  ],
  child: MaterialApp(
    home: PlayerScreen(
      sceneId: scene.id,
      initialScene: scene,
      queue: queue,
      now: now,
    ),
  ),
);

Future<void> _pumpFrames(WidgetTester tester, [int frames = 3]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump();
  }
}

void main() {
  late _FakeVideoPlatform platform;
  late _FakeApi api;

  setUp(() {
    platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    api = _FakeApi();
  });

  group('PlayerTimeline', () {
    test('prefers known scene duration and adds offset once', () {
      final total = PlayerTimeline.resolvedDuration(
        sceneDurationSeconds: 120,
        streamDuration: const Duration(seconds: 40),
        streamStart: const Duration(seconds: 80),
      );
      expect(total, const Duration(seconds: 120));
      expect(
        PlayerTimeline.position(
          streamPosition: const Duration(seconds: 5),
          streamStart: const Duration(seconds: 80),
          duration: total,
        ),
        const Duration(seconds: 85),
      );
    });

    test(
      'remaining-only duration is extended by offset without truncation',
      () {
        final total = PlayerTimeline.resolvedDuration(
          sceneDurationSeconds: 0,
          streamDuration: const Duration(seconds: 40),
          streamStart: const Duration(seconds: 80),
        );
        expect(total, const Duration(seconds: 120));
        expect(
          PlayerTimeline.position(
            streamPosition: const Duration(seconds: 5),
            streamStart: const Duration(seconds: 80),
            duration: total,
          ),
          const Duration(seconds: 85),
        );
      },
    );

    test('unknown duration does not clamp position', () {
      expect(
        PlayerTimeline.position(
          streamPosition: const Duration(seconds: 90),
          streamStart: const Duration(seconds: 30),
          duration: Duration.zero,
          durationKnown: false,
        ),
        const Duration(seconds: 120),
      );
    });
  });

  testWidgets(
    'runtime playback error keeps position and offers retry that resumes playback',
    (tester) async {
      await tester.pumpWidget(
        _app(_scene('http://test.test/scene/1/stream.mp4'), api),
      );
      await _pumpFrames(tester);
      expect(platform.created, hasLength(1));
      final first = platform.created.first;
      platform.emitInitialized(first.id);
      await _pumpFrames(tester);
      expect(first.playCalls, greaterThanOrEqualTo(1));

      // Let the position timer report a non-zero stream position.
      first.position = const Duration(seconds: 25);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);

      platform.emitError(first.id, 'decoder failed');
      await _pumpFrames(tester);

      expect(find.textContaining('播放中断'), findsOneWidget);
      expect(find.text('重试播放'), findsOneWidget);

      // The controls overlay covers the retry button; hide it like a user tap.
      await tester.tapAt(const Offset(40, 200));
      await _pumpFrames(tester, 2);
      await tester.tap(find.text('重试播放'));
      await _pumpFrames(tester);
      expect(platform.created, hasLength(2));
      final second = platform.created.last;
      expect(
        second.uri,
        contains('start=25'),
        reason: 'retry must resume from the current valid position',
      );

      platform.emitInitialized(second.id);
      await _pumpFrames(tester, 5);

      expect(second.playCalls, greaterThanOrEqualTo(1));
      expect(find.textContaining('播放中断'), findsNothing);
      expect(find.text('重试播放'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester);
    },
  );

  testWidgets(
    'exiting during a delayed stream switch never plays or disposes the candidate twice',
    (tester) async {
      api.streams = const [
        SceneStreamEndpoint(
          url: 'http://test.test/scene/1/stream.mp4?resolution=720p',
          label: 'Direct stream',
          mimeType: 'video/mp4',
        ),
      ];
      await tester.pumpWidget(
        _app(_scene('http://test.test/scene/1/stream'), api),
      );
      await _pumpFrames(tester, 5);
      expect(platform.created, hasLength(1));
      final first = platform.created.first;
      platform.emitInitialized(first.id);
      await _pumpFrames(tester, 5);

      // The alternate stream controller is now waiting for initialization.
      expect(platform.created.length, greaterThanOrEqualTo(2));
      final candidate = platform.created[1];

      // Exit the page while the candidate is still initializing.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, 5);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _pumpFrames(tester, 5);
      expect(first.disposeCalls, 1);
      expect(candidate.disposeCalls, 1);

      // If initialization finishes after disposal, it must not start playback.
      platform.emitInitialized(candidate.id);
      await _pumpFrames(tester, 10);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _pumpFrames(tester, 5);

      expect(
        candidate.playCalls,
        0,
        reason: 'a candidate disposed after page exit must never be played',
      );
      expect(candidate.disposeCalls, 1);
      expect(first.disposeCalls, 1);
    },
  );

  testWidgets(
    'progress write-back reports timeline position, pause, play count, completion and dispose',
    (tester) async {
      var now = DateTime(2026);
      final scene = _scene('http://test.test/scene/1/stream.mp4');
      await tester.pumpWidget(_app(scene, api, now: () => now));
      await _pumpFrames(tester);
      expect(platform.created, hasLength(1));
      final player = platform.created.first;
      platform.emitInitialized(
        player.id,
        duration: const Duration(seconds: 120),
      );
      await _pumpFrames(tester, 5);
      expect(player.playCalls, greaterThanOrEqualTo(1));

      player.position = const Duration(seconds: 25);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);

      now = now.add(const Duration(seconds: 4));
      player.position = const Duration(seconds: 30);
      await tester.pump(const Duration(milliseconds: 150));
      now = now.add(const Duration(seconds: 2));
      player.position = const Duration(seconds: 35);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      expect(api.playCalls, ['1']);

      // Pausing flushes the accumulated progress and timeline position.
      await tester.tap(find.byTooltip('暂停'));
      await _pumpFrames(tester, 5);
      expect(api.activityCalls, isNotEmpty);
      final paused = api.activityCalls.last;
      expect(paused['id'], '1');
      expect(paused['resumeTime'], closeTo(35, 0.001));
      expect(paused['playDuration'], closeTo(6, 0.001));

      // Resume and finish: completion writes resume 0 exactly once.
      await tester.tap(find.byTooltip('播放'));
      await _pumpFrames(tester, 3);
      now = now.add(const Duration(seconds: 3));
      player.position = const Duration(seconds: 40);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      final beforeComplete = api.activityCalls.length;
      platform.emitCompleted(player.id, const Duration(seconds: 120));
      await _pumpFrames(tester, 5);
      final completedCalls = api.activityCalls.skip(beforeComplete).toList();
      expect(completedCalls, isNotEmpty);
      expect(completedCalls.last['resumeTime'], 0);
      expect(
        completedCalls.fold<double>(
          0,
          (sum, call) => sum + (call['playDuration'] as double),
        ),
        closeTo(3, 0.001),
      );
      expect(completedCalls.where((call) => call['resumeTime'] == 0).length, 1);
      expect(api.playCalls, ['1']);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _pumpFrames(tester);
      expect(player.disposeCalls, 1);
      expect(api.activityCalls.length, beforeComplete + completedCalls.length);
    },
  );

  testWidgets('exiting without playback submits no progress or play count', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(_scene('http://test.test/scene/1/stream.mp4'), api),
    );
    await _pumpFrames(tester, 3);
    expect(platform.created, hasLength(1));
    final player = platform.created.first;
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFrames(tester, 5);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await _pumpFrames(tester, 3);
    expect(api.activityCalls, isEmpty);
    expect(api.playCalls, isEmpty);
    expect(player.disposeCalls, 1);
  });

  testWidgets(
    'stream switch keeps one tracker and reports timeline position after offset',
    (tester) async {
      api.streams = const [
        SceneStreamEndpoint(
          url: 'http://test.test/scene/1/stream.mp4?resolution=720p',
          label: 'Direct stream',
          mimeType: 'video/mp4',
        ),
      ];
      api.streamsGate = Completer<void>();
      var now = DateTime(2026);
      await tester.pumpWidget(
        _app(_scene('http://test.test/scene/1/stream'), api, now: () => now),
      );
      await _pumpFrames(tester);
      final first = platform.created.first;
      platform.emitInitialized(
        first.id,
        duration: const Duration(seconds: 120),
      );
      await _pumpFrames(tester, 5);
      first.position = const Duration(seconds: 20);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);

      api.streamsGate!.complete();
      await _pumpFrames(tester, 5);
      expect(platform.created, hasLength(2));
      final second = platform.created.last;
      expect(second.uri, contains('start=20'));
      platform.emitInitialized(
        second.id,
        duration: const Duration(seconds: 100),
      );
      await _pumpFrames(tester, 5);
      expect(second.playCalls, greaterThanOrEqualTo(1));

      second.position = const Duration(seconds: 5);
      await tester.pump(const Duration(milliseconds: 150));
      now = now.add(const Duration(seconds: 4));
      second.position = const Duration(seconds: 8);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      expect(api.playCalls, ['1'], reason: '切流不重建 tracker、不重复累计');
      await tester.tap(find.byTooltip('暂停'));
      await _pumpFrames(tester, 5);
      final last = api.activityCalls.last;
      expect(last['resumeTime'], closeTo(28, 0.001));
      expect(
        api.activityCalls.fold<double>(
          0,
          (sum, call) => sum + (call['playDuration'] as double),
        ),
        closeTo(7, 0.001),
        reason: '切流不重建 tracker、不重复累计',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, 5);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _pumpFrames(tester, 3);
    },
  );

  testWidgets('switching server stops old playback and isolates writes', (
    tester,
  ) async {
    final apiA = api;
    final apiB = _FakeApi();
    final sessionState = StateProvider<ServerSession?>(
      (ref) => _session(id: 'a'),
    );
    final apiState = StateProvider<StashApiClient?>((ref) => apiA);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeServerSessionProvider.overrideWith(
            (ref) => ref.watch(sessionState),
          ),
          stashApiProvider.overrideWith((ref) => ref.watch(apiState)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final session = ref.watch(activeServerSessionProvider)!;
              final scene = _scene(
                '${session.baseUrl}/scene/1/stream.mp4',
                id: '1',
              );
              return PlayerScreen(sceneId: '1', initialScene: scene);
            },
          ),
        ),
      ),
    );
    await _pumpFrames(tester);
    final first = platform.created.first;
    platform.emitInitialized(first.id);
    await _pumpFrames(tester, 5);
    first.position = const Duration(seconds: 10);
    await tester.pump(const Duration(milliseconds: 150));
    await _pumpFrames(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlayerScreen)),
    );
    container.read(apiState.notifier).state = apiB;
    container.read(sessionState.notifier).state = _session(
      id: 'b',
      baseUrl: 'http://b.test',
    );
    await _pumpFrames(tester, 10);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await _pumpFrames(tester, 5);

    expect(first.disposeCalls, 1);
    expect(platform.created, hasLength(2));
    final second = platform.created.last;
    expect(second.uri, startsWith('http://b.test/'));
    expect(apiA.activityCalls, isNotEmpty);
    expect(apiA.activityCalls.every((c) => c['id'] == '1'), isTrue);
    expect(apiB.activityCalls, isEmpty);

    platform.emitInitialized(second.id);
    await _pumpFrames(tester, 5);
    second.position = const Duration(seconds: 5);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFrames(tester, 5);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await _pumpFrames(tester, 3);
    expect(apiB.activityCalls, isNotEmpty);
    expect(apiB.activityCalls.every((c) => c['id'] == '1'), isTrue);
  });

  testWidgets(
    'replay after completion keeps writing progress and records play count once',
    (tester) async {
      var now = DateTime(2026);
      final scene = _scene('http://test.test/scene/1/stream.mp4');
      await tester.pumpWidget(_app(scene, api, now: () => now));
      await _pumpFrames(tester);
      final player = platform.created.first;
      platform.emitInitialized(player.id);
      await _pumpFrames(tester, 5);
      player.position = const Duration(seconds: 10);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      now = now.add(const Duration(seconds: 3));
      player.position = const Duration(seconds: 15);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      now = now.add(const Duration(seconds: 3));
      player.position = const Duration(seconds: 20);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      expect(api.playCalls, ['1']);

      platform.emitCompleted(player.id, const Duration(seconds: 120));
      await _pumpFrames(tester, 5);
      final completedCalls = api.activityCalls
          .where((c) => c['resumeTime'] == 0)
          .toList();
      expect(completedCalls, isNotEmpty);

      // Restart playback from the beginning: the tracker must accept updates again.
      await tester.tap(find.byTooltip('播放'));
      await _pumpFrames(tester, 5);
      player.position = const Duration(seconds: 10);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      now = now.add(const Duration(seconds: 3));
      player.position = const Duration(seconds: 15);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      now = now.add(const Duration(seconds: 3));
      player.position = const Duration(seconds: 20);
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpFrames(tester);
      expect(api.playCalls, ['1'], reason: '同一场景重播不重复累计播放次数');
      await tester.tap(find.byTooltip('暂停'));
      await _pumpFrames(tester, 5);
      final afterReplay = api.activityCalls.last;
      expect(afterReplay['resumeTime'], closeTo(20, 0.001));
      expect(afterReplay['playDuration'], greaterThan(0));

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, 5);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _pumpFrames(tester, 3);
    },
  );
}
