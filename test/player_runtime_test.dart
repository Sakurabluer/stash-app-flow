import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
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
}

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');
  List<SceneStreamEndpoint> streams = const [];

  @override
  Future<List<SceneStreamEndpoint>> findSceneStreams(String id) async =>
      streams;
}

Scene _scene(String streamUrl, {double duration = 120}) => Scene(
  id: '1',
  title: 'Sample',
  fileName: 'sample.mp4',
  filePath: '/media/sample.mp4',
  details: '',
  date: null,
  rating100: null,
  playCount: 0,
  resumeSeconds: 0,
  screenshotUrl: '',
  streamUrl: streamUrl,
  durationSeconds: duration,
  width: 1280,
  height: 720,
  sizeBytes: 1024,
  tags: const [],
);

ServerSession _session() => ServerSession(
  server: const SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://test.test',
    version: '0.31.1',
    sceneCount: 1,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

Widget _app(Scene scene, _FakeApi api) => ProviderScope(
  overrides: [
    activeServerSessionProvider.overrideWith((ref) => _session()),
    stashApiProvider.overrideWith((ref) => api),
  ],
  child: MaterialApp(
    home: PlayerScreen(sceneId: scene.id, initialScene: scene),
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

    test('remaining-only duration is extended by offset without truncation', () {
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
    });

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
}
