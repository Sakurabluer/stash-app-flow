import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/widgets/image_widgets.dart';
import 'package:stash_mobile/shared/widgets/scene_widgets.dart';
import 'package:stash_mobile/shared/widgets/stash_network_image.dart';

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'srv',
    name: 'srv',
    baseUrl: 'http://stash.test:9999',
    version: '0.31.1',
    sceneCount: 0,
    tagCount: 0,
  ),
  apiKey: 'test-only-key',
);

Scene _scene(String screenshot) => Scene.fromJson({
  'id': '1',
  'title': '示例',
  'files': [
    {
      'basename': 'a.mp4',
      'path': '/media/a.mp4',
      'duration': 60,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': {'screenshot': screenshot},
});

void main() {
  testWidgets('decode width is quantized and capped by layout and DPR', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 3, size: Size(400, 800)),
        child: Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(computeStashDecodeWidth(context, 120), 384);
    expect(computeStashDecodeWidth(context, 120, scale: 2), 768);
    expect(computeStashDecodeWidth(context, 2000), 1600);
    expect(computeStashDecodeWidth(context, 10, cap: 500), 64);
    expect(computeStashDecodeWidth(context, double.infinity), 64);
    expect(computeStashDecodeWidth(context, 0), 64);
  });

  testWidgets('SceneCard uses a static placeholder and no CachedNetworkImage', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeServerSessionProvider.overrideWithValue(_session())],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 220,
              child: SceneCard(
                scene: _scene('http://stash.test:9999/scene/1/screenshot'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.filterQuality, FilterQuality.low);
    expect(image.image, isA<ResizeImage>());
    final resized = image.image as ResizeImage;
    final raw = resized.imageProvider as CachedNetworkImageProvider;
    expect(raw.cacheKey, 'srv:http://stash.test:9999/scene/1/screenshot');
    expect(raw.headers, {'ApiKey': 'test-only-key'});
    expect(resized.width, 256);
  });

  testWidgets('foreign media URLs fall back without building a provider', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeServerSessionProvider.overrideWithValue(_session())],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 100,
              height: 100,
              child: SceneImage(
                scene: _scene('http://evil.test/screenshot.jpg'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
  });

  testWidgets('media URL query keys are stripped from cache keys', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeServerSessionProvider.overrideWithValue(_session())],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 128,
              height: 128,
              child: AuthenticatedImage(
                url: 'http://stash.test:9999/image/1?apikey=leak',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    final resized = image.image as ResizeImage;
    final raw = resized.imageProvider as CachedNetworkImageProvider;
    expect(raw.cacheKey, 'srv:http://stash.test:9999/image/1');
    expect(raw.headers, {'ApiKey': 'test-only-key'});
    expect(raw.url, isNot(contains('leak')));
    expect(resized.width, 128);
  });

  testWidgets('AuthenticatedImage exposes retry in its error builder', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeServerSessionProvider.overrideWithValue(_session())],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: AuthenticatedImage(url: 'http://stash.test:9999/image/1'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final network = tester.widget<StashNetworkImage>(
      find.byType(StashNetworkImage),
    );
    expect(network.errorBuilder, isNotNull);
    expect(network.url, 'http://stash.test:9999/image/1');
  });

  test('provider builder wraps the raw provider in ResizeImage', () {
    final resized =
        buildStashImageProvider(
              imageUrl: 'http://stash.test:9999/image/1',
              cacheKey: 'srv:http://stash.test:9999/image/1',
              apiKey: 'test-only-key',
              decodeWidth: 512,
            )
            as ResizeImage;
    expect(resized.width, 512);
    final raw = resized.imageProvider as CachedNetworkImageProvider;
    expect(raw.cacheKey, 'srv:http://stash.test:9999/image/1');
    expect(raw.headers, {'ApiKey': 'test-only-key'});
    expect(
      buildStashImageProvider(
        imageUrl: 'http://stash.test:9999/image/1',
        cacheKey: 'srv:http://stash.test:9999/image/1',
        apiKey: 'test-only-key',
      ),
      isA<CachedNetworkImageProvider>(),
    );
  });
}
