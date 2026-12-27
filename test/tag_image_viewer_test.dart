import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/tags/tag_browsing_screens.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';
import 'package:stash_mobile/shared/widgets/zoomable_image_viewport.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');
  int calls = 0;
  bool failNext = false;
  Completer<void>? gate;

  @override
  Future<ImagePage> findImages({
    int page = 1,
    int perPage = 30,
    String? tagId,
    String? query,
    Map<String, dynamic>? imageFilter,
    String sort = 'created_at',
    String direction = 'DESC',
  }) async {
    calls++;
    if (gate != null) await gate!.future;
    if (failNext) {
      failNext = false;
      throw const StashApiException('下一页失败');
    }
    if (page == 1) {
      return ImagePage(
        items: [for (var i = 1; i <= 30; i++) _image('i$i')],
        total: 31,
      );
    }
    return ImagePage(items: [_image('i31')], total: 31);
  }
}

StashImage _image(String id) => StashImage(
  id: id,
  title: '图片 $id',
  thumbnailUrl: '',
  imageUrl: '',
  width: 640,
  height: 480,
  filePaths: ['/media/$id.jpg'],
);

ServerSession _session([String id = 'a']) => ServerSession(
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

Future<void> _pumpViewer(
  WidgetTester tester,
  _FakeApi api, {
  StateProvider<ServerSession?>? session,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeServerSessionProvider.overrideWith(
          (ref) => session == null ? _session() : ref.watch(session),
        ),
        stashApiProvider.overrideWith((ref) => api),
      ],
      child: MaterialApp(
        home: TagImageViewer(
          tagId: 'tag1',
          query: '',
          initialItems: [for (var i = 1; i <= 30; i++) _image('i$i')],
          total: 31,
          page: 1,
          initialId: 'i1',
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'tag image viewer swipes, loads the next page and shows page count',
    (tester) async {
      final api = _FakeApi();
      await _pumpViewer(tester, api);
      expect(find.text('图片 i1'), findsOneWidget);
      expect(find.text('1 / 31'), findsOneWidget);

      await tester.tap(find.text('下一张'));
      await tester.pumpAndSettle();
      expect(find.text('图片 i2'), findsOneWidget);
      expect(find.text('2 / 31'), findsOneWidget);
      expect(find.byType(ZoomableImageViewport), findsOneWidget);

      // Move to the last loaded page: triggers loading the remaining image.
      for (var i = 0; i < 28; i++) {
        await tester.tap(find.text('下一张'));
        await tester.pumpAndSettle();
      }
      expect(find.text('图片 i30'), findsOneWidget);
      expect(find.text('30 / 31'), findsOneWidget);
      expect(api.calls, greaterThan(0));

      await tester.tap(find.text('下一张'));
      await tester.pumpAndSettle();
      expect(find.text('图片 i31'), findsOneWidget);
      expect(find.text('31 / 31'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tag image viewer stops loading after server switch', (
    tester,
  ) async {
    final api = _FakeApi()..failNext = true;
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    await _pumpViewer(tester, api, session: session);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TagImageViewer)),
    );
    container.read(session.notifier).state = _session('b');
    await tester.pump();
    expect(find.text('服务器已切换，请返回后重新打开图片。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tag image viewer uses dark immersive theme in all branches', (
    tester,
  ) async {
    final api = _FakeApi();
    await _pumpViewer(tester, api);
    final context = tester.element(find.byType(Scaffold));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      const Color(0xFF13211E),
    );
  });

  testWidgets(
    'switching server during a page load resets loading so paging continues after switching back',
    (tester) async {
      final api = _FakeApi()..gate = Completer<void>();
      final session = StateProvider<ServerSession?>((ref) => _session('a'));
      await _pumpViewer(tester, api, session: session);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TagImageViewer)),
      );
      // Move to the last loaded image, then swipe to the tail loading page.
      for (var i = 0; i < 29; i++) {
        await tester.tap(find.text('下一张'));
        await tester.pumpAndSettle();
      }
      expect(find.text('30 / 31'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(api.calls, 1);

      container.read(session.notifier).state = _session('b');
      await tester.pump();
      api.gate!.complete();
      api.gate = null;
      await tester.pumpAndSettle();
      container.read(session.notifier).state = _session('a');
      await tester.pumpAndSettle();
      // Loading state must be reset; moving forward loads the next page again.
      await tester.tap(find.text('下一张'));
      await tester.pumpAndSettle();
      expect(api.calls, greaterThanOrEqualTo(2));
      expect(find.text('图片 i31'), findsOneWidget);
      expect(find.text('31 / 31'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
