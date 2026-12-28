import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/core/settings/app_settings.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/player/playback_queue.dart';
import 'package:stash_mobile/features/player/player_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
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
  int disposeCalls = 0;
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
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {
    players[playerId]!.playCalls++;
  }

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    players[playerId]!.position = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      players[playerId]!.position;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.shrink();

  void emitInitialized(int playerId) {
    players[playerId]!.events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 120),
        size: const Size(1280, 720),
        rotationCorrection: 0,
      ),
    );
  }

  void emitCompleted(int playerId) {
    final player = players[playerId]!;
    player.position = const Duration(seconds: 120);
    player.events.add(VideoEvent(eventType: VideoEventType.completed));
  }
}

Scene _scene(String id, {double resumeSeconds = 0}) => Scene(
  id: id,
  title: '视频 $id',
  fileName: '$id.mp4',
  filePath: '/media/$id.mp4',
  details: '',
  date: null,
  rating100: null,
  playCount: 0,
  resumeSeconds: resumeSeconds,
  screenshotUrl: '',
  streamUrl: 'http://test.test/scene/$id/stream.mp4',
  durationSeconds: 120,
  width: 1280,
  height: 720,
  sizeBytes: 1024,
  tags: const [],
  files: [SceneFile(path: '/media/$id.mp4', basename: '$id.mp4')],
);

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  final Map<String, Scene> scenes = {
    for (final id in ['v1', 'v2', 'v3']) id: _scene(id),
  };
  final List<List<String>> sceneRequests = [];
  final Set<String> failingIds = {};
  Completer<void>? gate;
  Set<String> gateIds = {};
  final activityCalls = <Map<String, dynamic>>[];

  @override
  Future<List<Scene>> scenesByIds(List<String> ids) async {
    sceneRequests.add(List.of(ids));
    final gated = ids.any(gateIds.contains);
    final pending = gate;
    if (gated && pending != null) await pending.future;
    if (ids.any(failingIds.contains)) {
      throw const StashApiException('队列加载失败');
    }
    return [
      for (final id in ids)
        if (scenes[id] != null) scenes[id]!,
    ];
  }

  @override
  Future<List<SceneStreamEndpoint>> findSceneStreams(String id) async =>
      const [];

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
  Future<int> addScenePlay(String id) async => 1;
}

class _Directory extends DirectoryController {
  @override
  DirectoryState build() => DirectoryState(
    loading: false,
    complete: true,
    index: DirectoryIndex(
      videos: {
        for (final id in ['v1', 'v2', 'v3'])
          id: DirectoryVideo(id: id, createdAt: '', paths: ['/media/$id.mp4']),
      },
      scanRoots: const ['/media'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '1', path: '/media')],
    ),
  );
}

class _Scan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

class _EmptyFavorites extends FavoritesController {
  @override
  Future<Set<String>> build() async => const <String>{};
}

class _Images extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://test.test',
    version: '0.31.1',
    sceneCount: 3,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

Future<void> _pumpFrames(WidgetTester tester, [int frames = 5]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeVideoPlatform platform;
  late _FakeApi api;

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    api = _FakeApi();
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    Size size = const Size(360, 640),
    double textScale = 1,
    bool recursive = false,
  }) async {
    tester.view.reset();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: recursive ? '/contents' : '/directory',
      routes: [
        GoRoute(
          path: '/directory',
          builder: (_, _) => const DirectoryScreen(path: '/media'),
        ),
        GoRoute(
          path: '/contents',
          builder: (_, _) =>
              const DirectoryScreen(path: '/media', recursive: true),
        ),
        GoRoute(
          path: '/player/:id',
          builder: (_, state) {
            final extra = state.extra;
            final args = extra is PlayerRouteArgs ? extra : null;
            return PlayerScreen(
              sceneId: state.pathParameters['id']!,
              initialScene: args?.scene ?? (extra is Scene ? extra : null),
              queue: args?.queue,
            );
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => _session()),
          stashApiProvider.overrideWith((ref) => api),
          directoryProvider.overrideWith(_Directory.new),
          scanProvider.overrideWith(_Scan.new),
          favoritesProvider.overrideWith(_EmptyFavorites.new),
          directoryImagesProvider.overrideWith(_Images.new),
          directoryImageCountProvider.overrideWith((ref, arg) async => 0),
          folderImageCountsProvider.overrideWith(
            (ref, arg) async => const <String, int>{},
          ),
          continueWatchingProvider.overrideWith((ref) async => const <Scene>[]),
          recentScenesProvider.overrideWith(
            (ref) async => const ScenePage(items: [], total: 0),
          ),
        ],
        child: MaterialApp.router(
          theme: buildStashTheme(),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pump();
    await _pumpFrames(tester, 10);
    return router;
  }

  Finder tooltipButton(String tooltip) => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == tooltip,
  );

  Future<void> tapPlay(WidgetTester tester, {bool last = false}) async {
    final finder = find.text('播放');
    final target = last ? finder.last : finder.first;
    await tester.ensureVisible(target);
    await _pumpFrames(tester, 3);
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 400));
    await _pumpFrames(tester, 10);
  }

  testWidgets(
    'directory play button opens queue; next/previous stay on one route',
    (tester) async {
      final router = await pumpApp(tester);
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(find.text('v3'), findsOneWidget);

      // The play button lives next to each card; open the first scene's player.
      await tapPlay(tester);
      expect(router.state.uri.path, '/player/v1');
      expect(platform.created, hasLength(1));
      platform.emitInitialized(platform.created.last.id);
      await _pumpFrames(tester, 5);
      expect(find.text('视频 v1'), findsOneWidget);

      // Previous is disabled at the start of the queue.
      expect(find.byTooltip('上一部'), findsOneWidget);
      expect(tester.widget<IconButton>(tooltipButton('上一部')).onPressed, isNull);
      expect(find.byTooltip('下一部'), findsOneWidget);

      await tester.tap(tooltipButton('下一部'));
      await _pumpFrames(tester, 8);
      expect(router.state.uri.path, '/player/v1', reason: '切换场景不 push 新路由');
      expect(find.text('视频 v2'), findsOneWidget);
      expect(platform.created, hasLength(2));
      expect(platform.created.last.uri, contains('/scene/v2/'));
      platform.emitInitialized(platform.created.last.id);
      await _pumpFrames(tester, 5);

      await tester.tap(tooltipButton('下一部'));
      await _pumpFrames(tester, 8);
      expect(find.text('视频 v3'), findsOneWidget);
      expect(platform.created, hasLength(3));
      platform.emitInitialized(platform.created.last.id);
      await _pumpFrames(tester, 5);
      expect(tester.widget<IconButton>(tooltipButton('下一部')).onPressed, isNull);

      await tester.tap(tooltipButton('上一部'));
      await _pumpFrames(tester, 8);
      expect(find.text('视频 v2'), findsOneWidget);

      // Back returns to the source directory once.
      await tester.tap(tooltipButton('返回'));
      await tester.pump(const Duration(milliseconds: 400));
      await _pumpFrames(tester, 10);
      expect(router.state.uri.path, '/directory');
      expect(find.text('v1'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(find.text('v3'), findsOneWidget);
      expect(find.text('播放'), findsNWidgets(3));
      await tester.pump(const Duration(milliseconds: 400));
      await _pumpFrames(tester, 10);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _pumpFrames(tester, 5);
      expect(platform.created.every((p) => p.disposeCalls == 1), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('aggregate page also builds queue and keeps order', (
    tester,
  ) async {
    await pumpApp(tester, recursive: true);
    expect(find.text('3 部视频（含子目录）'), findsOneWidget);
    await tapPlay(tester);
    platform.emitInitialized(platform.created.first.id);
    await _pumpFrames(tester, 5);
    expect(find.byTooltip('下一部'), findsOneWidget);
    await tester.tap(tooltipButton('下一部'));
    await _pumpFrames(tester, 8);
    expect(find.text('视频 v2'), findsOneWidget);
    expect(platform.created.last.uri, contains('/scene/v2/'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'queue loading state, failure keeps playback and retry succeeds',
    (tester) async {
      tester.view.reset();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scene1 = _scene('v1');
      final spec = PlaybackQueueSpec(
        serverId: 'a',
        ids: const ['v1', 'v2', 'v3'],
        initialIndex: 0,
        initialScene: scene1,
        initialCache: {'v1': scene1},
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeServerSessionProvider.overrideWith((ref) => _session()),
            stashApiProvider.overrideWith((ref) => api),
            continueWatchingProvider.overrideWith(
              (ref) async => const <Scene>[],
            ),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: PlayerScreen(
              sceneId: 'v1',
              initialScene: scene1,
              queue: spec,
            ),
          ),
        ),
      );
      await _pumpFrames(tester, 5);
      expect(platform.created, hasLength(1));
      platform.emitInitialized(platform.created.first.id);
      await _pumpFrames(tester, 5);

      // Queue request for v2 is gated and then fails.
      api.failingIds.add('v2');
      api.gate = Completer<void>();
      api.gateIds = {'v2'};
      await tester.tap(tooltipButton('下一部'));
      await tester.pump();
      expect(find.text('正在加载队列…'), findsOneWidget);
      expect(find.text('视频 v1'), findsOneWidget);
      expect(platform.created, hasLength(1));

      api.gate!.complete();
      api.gate = null;
      await _pumpFrames(tester, 8);
      expect(find.textContaining('队列加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('视频 v1'), findsOneWidget);
      expect(platform.created, hasLength(1), reason: '失败保留当前播放');

      api.failingIds.clear();
      await tester.tap(find.text('重试'));
      await _pumpFrames(tester, 8);
      expect(find.textContaining('队列加载失败'), findsNothing);
      expect(find.text('视频 v2'), findsOneWidget);
      expect(platform.created, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('auto play next toggles via menu, persists and advances once', (
    tester,
  ) async {
    final router = await pumpApp(tester);
    await tapPlay(tester);
    platform.emitInitialized(platform.created.first.id);
    await _pumpFrames(tester, 5);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlayerScreen)),
    );
    expect(container.read(playerAutoPlayNextProvider), isFalse);

    // Completion without auto-play does not advance.
    platform.emitCompleted(platform.created.first.id);
    await _pumpFrames(tester, 8);
    expect(find.text('视频 v1'), findsOneWidget);
    expect(platform.created, hasLength(1));

    // Enable from the top menu and confirm persistence.
    await tester.tap(find.byTooltip('自动连播'));
    await _pumpFrames(tester, 20);
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<bool>, '自动连播'));
    await _pumpFrames(tester, 20);
    expect(container.read(playerAutoPlayNextProvider), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(playerAutoPlayNextKey), isTrue);

    // Restart playback from the beginning, then complete: advances once.
    await tester.tap(tooltipButton('播放'));
    await _pumpFrames(tester, 5);
    platform.emitCompleted(platform.created.first.id);
    await _pumpFrames(tester, 10);
    expect(find.text('视频 v2'), findsOneWidget);
    expect(platform.created, hasLength(2));
    expect(platform.created.last.uri, contains('/scene/v2/'));
    expect(router.state.uri.path, '/player/v1');
    platform.emitInitialized(platform.created.last.id);
    await _pumpFrames(tester, 5);
    expect(platform.created.last.playCalls, greaterThanOrEqualTo(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto play next does not advance past the last item', (
    tester,
  ) async {
    final router = await pumpApp(tester);
    await tapPlay(tester, last: true);
    expect(find.text('视频 v3'), findsOneWidget);
    platform.emitInitialized(platform.created.first.id);
    await _pumpFrames(tester, 5);

    await tester.tap(find.byTooltip('自动连播'));
    await _pumpFrames(tester, 20);
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<bool>, '自动连播'));
    await _pumpFrames(tester, 20);

    platform.emitCompleted(platform.created.first.id);
    await _pumpFrames(tester, 10);
    expect(find.text('视频 v3'), findsOneWidget);
    expect(platform.created, hasLength(1));
    expect(router.state.uri.path, '/player/v3');
    expect(tester.takeException(), isNull);
  });

  testWidgets('queue controls fit narrow and landscape screens at 1.5x text', (
    tester,
  ) async {
    for (final size in const [Size(360, 640), Size(880, 412)]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      platform = _FakeVideoPlatform();
      VideoPlayerPlatform.instance = platform;
      await pumpApp(tester, size: size, textScale: 1.5);
      await tapPlay(tester);
      platform.emitInitialized(platform.created.first.id);
      await _pumpFrames(tester, 5);
      expect(find.byTooltip('上一部'), findsOneWidget);
      expect(find.byTooltip('下一部'), findsOneWidget);
      expect(find.byTooltip('自动连播'), findsOneWidget);
      expect(find.byTooltip('播放速度'), findsOneWidget);
      expect(find.byTooltip('返回'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size at 1.5x');
    }
  });
}
