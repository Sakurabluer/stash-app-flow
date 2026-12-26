import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_image_viewer.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';
import 'package:stash_mobile/shared/widgets/image_widgets.dart';
import 'package:stash_mobile/shared/widgets/zoomable_image_viewport.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  final images = List.generate(
    4,
    (i) => StashImage(
      id: 'i${i + 1}',
      title: '第${i + 1}张',
      thumbnailUrl: '',
      imageUrl: '',
      width: 640,
      height: 480,
      filePaths: ['/media/第${i + 1}张.jpg'],
    ),
  );

  @override
  Future<ImagePage> findImages({
    int page = 1,
    int perPage = 30,
    String? tagId,
    String? query,
    Map<String, dynamic>? imageFilter,
    String sort = 'created_at',
    String direction = 'DESC',
  }) async => ImagePage(items: images, total: images.length);

  @override
  Future<List<StashImage>> imagesByIds(List<String> ids) async => images;
}

class _Directory extends DirectoryController {
  @override
  DirectoryState build() => DirectoryState(
    loading: false,
    index: DirectoryIndex(
      videos: const {},
      scanRoots: const ['/media'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '1', path: '/media')],
    ),
  );
}

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://a.test',
    version: '0.31.1',
    sceneCount: 0,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

const _query = (
  path: '/media',
  recursive: false,
  byDate: true,
  descending: true,
);

Future<ProviderContainer> _pumpViewer(WidgetTester tester) async {
  final container = ProviderContainer(
    overrides: [
      activeServerSessionProvider.overrideWith((ref) => _session()),
      stashApiProvider.overrideWith((ref) => _FakeApi()),
      directoryProvider.overrideWith(_Directory.new),
    ],
  );
  addTearDown(container.dispose);
  final sub = container.listen(directoryImagesProvider(_query), (_, _) {});
  addTearDown(sub.close);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: DirectoryImageViewer(query: _query, initialId: 'i1'),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  return container;
}

PageView _pageView(WidgetTester tester) =>
    tester.widget<PageView>(find.byType(PageView));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('zoomed viewport fills the page and double tap toggles zoom', (
    tester,
  ) async {
    await _pumpViewer(tester);
    expect(find.byType(ZoomableImageViewport), findsOneWidget);
    final viewport = find.byType(ZoomableImageViewport);
    final size = tester.getSize(viewport);
    final viewerSize = tester.getSize(find.byType(InteractiveViewer));
    expect(viewerSize, size, reason: '缩放区域应覆盖整页，包括黑边');

    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), 1);

    final center = tester.getCenter(viewport);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(controller.value.getMaxScaleOnAxis(), closeTo(2.5, 0.01));
    expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
    expect(_pageView(tester).physics, isNull);
  });

  testWidgets('multi touch disables paging until the second finger lifts', (
    tester,
  ) async {
    await _pumpViewer(tester);
    final viewport = find.byType(ZoomableImageViewport);
    final center = tester.getCenter(viewport);
    final first = await tester.startGesture(center - const Offset(40, 0));
    await tester.pump();
    expect(_pageView(tester).physics, isNull);
    final second = await tester.startGesture(center + const Offset(40, 0));
    await tester.pump();
    expect(
      _pageView(tester).physics,
      isA<NeverScrollableScrollPhysics>(),
      reason: '双指按下时立即停止翻页，手势交给缩放',
    );
    await second.up();
    await tester.pump();
    expect(_pageView(tester).physics, isNull);
    await first.up();
    await tester.pump();
    expect(_pageView(tester).physics, isNull);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('next and previous reset the zoom of the page being left', (
    tester,
  ) async {
    await _pumpViewer(tester);
    final viewport = find.byType(ZoomableImageViewport);
    final center = tester.getCenter(viewport);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

    await tester.tap(find.text('下一张'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(_pageView(tester).physics, isNull);

    await tester.tap(find.text('上一张'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
    expect(_pageView(tester).physics, isNull);
  });

  testWidgets('swiping away resets zoom before returning to the page', (
    tester,
  ) async {
    await _pumpViewer(tester);
    final viewport = find.byType(ZoomableImageViewport);
    final center = tester.getCenter(viewport);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(_pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

    // 复位后通过翻页返回，旧页缩放矩阵已重置。
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
  });

  testWidgets('SingleImageViewer uses the same full-page zoomable viewport', (
    tester,
  ) async {
    final image = _FakeApi().images.first;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeServerSessionProvider.overrideWithValue(_session())],
        child: MaterialApp(home: SingleImageViewer(image: image)),
      ),
    );
    await tester.pump();
    expect(find.byType(ZoomableImageViewport), findsOneWidget);
    final body = tester.getSize(find.byType(ZoomableImageViewport));
    expect(tester.getSize(find.byType(InteractiveViewer)), body);
  });
}
