import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/directories/directory_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/tag_media.dart';
import 'package:stash_mobile/shared/providers.dart';

class _Directory extends DirectoryController {
  @override
  DirectoryState build() => DirectoryState(
    loading: false,
    index: DirectoryIndex(
      videos: {},
      scanRoots: ['/pictures'],
      updatedAt: DateTime.utc(2026),
      folders: const [ServerFolder(id: '10', path: '/pictures')],
    ),
  );
}

void main() {
  testWidgets(
    'directory page switching natural sort direction does not refetch the index',
    (tester) async {
      final api = _WidgetImageApi();
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) =>
                const DirectoryScreen(path: '/pictures', images: true),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stashApiProvider.overrideWithValue(api),
            directoryProvider.overrideWith(_Directory.new),
            scanProvider.overrideWith(_WidgetScan.new),
            directoryImageCountProvider.overrideWith((ref, arg) async => 32),
          ],
          child: MaterialApp.router(
            theme: buildStashTheme(),
            routerConfig: router,
          ),
        ),
      );
      Future<void> waitFor(bool Function() condition, String reason) async {
        for (var i = 0; i < 200; i++) {
          if (condition()) return;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        fail('timed out waiting for $reason');
      }

      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      try {
        await waitFor(
          () => api.findPages.isNotEmpty,
          'initial by-date request',
        );
        await settle();
        expect(api.indexPages, isEmpty);
        expect(api.findPages, [1]);

        await tester.tap(find.byTooltip('排序'));
        await settle();
        await tester.tap(find.text('文件名（自然排序）'));
        await waitFor(() => api.details.isNotEmpty, 'natural details request');
        await settle();
        expect(api.indexPages, [1]);
        expect(api.findPages, [1]);

        await tester.tap(find.byTooltip('排序'));
        await settle();
        await tester.tap(find.text('切换为降序'));
        await waitFor(
          () => api.details.length >= 2,
          'descending details request',
        );
        await settle();
        expect(api.indexPages, [1]);
        expect(find.text('32 张图片（本层）'), findsOneWidget);
        expect(api.details.last.first, '32');

        // 自然排序首批详情失败后，重试只重拉详情，不重拉索引。
        // 实际步骤：先切到添加时间，再切回自然排序（触发一次详情请求），
        // 之后设 failNextDetails 让下一次详情请求失败，再切换降序触发失败重试。
        await tester.tap(find.byTooltip('排序'));
        await settle();
        await tester.tap(find.text('添加时间'));
        await waitFor(
          () => api.findPages.length >= 2,
          'by-date request after switching sort',
        );
        await settle();
        await tester.tap(find.byTooltip('排序'));
        await settle();
        await tester.tap(find.text('文件名（自然排序）'));
        await waitFor(
          () => api.details.length >= 3,
          'natural details request after switching back',
        );
        await settle();

        api.failNextDetails = true;
        final indexCallsBeforeFailure = List.of(api.indexPages);
        final detailCallsBeforeFailure = api.details.length;
        await tester.tap(find.byTooltip('排序'));
        await settle();
        await tester.tap(find.text('切换为降序'));
        await waitFor(
          () => find.text('重试').evaluate().isNotEmpty,
          'details failure retry entry',
        );
        expect(api.details.length, greaterThan(detailCallsBeforeFailure));
        expect(
          api.indexPages.length,
          indexCallsBeforeFailure.length,
          reason: '详情失败不额外请求索引',
        );

        await tester.tap(find.text('重试'));
        await waitFor(
          () => api.details.length > detailCallsBeforeFailure + 1,
          'details retry request',
        );
        await settle();
        expect(
          api.indexPages.length,
          indexCallsBeforeFailure.length,
          reason: '详情失败后的重试不重新请求索引',
        );
        expect(find.text('32 张图片（本层）'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 20));
      }
    },
  );
}

class _WidgetImageApi extends StashApiClient {
  _WidgetImageApi() : super(baseUrl: 'http://127.0.0.1', apiKey: 'test');

  final List<int> indexPages = [];
  final List<int> findPages = [];
  final List<List<String>> details = [];
  bool failNextDetails = false;

  @override
  Future<({List<DirectoryVideo> items, int total})> imageIndexPage(
    int page,
    Map<String, dynamic> imageFilter,
  ) async {
    indexPages.add(page);
    return (
      items: [
        for (var id = 32; id >= 1; id--)
          DirectoryVideo(
            id: '$id',
            createdAt: '',
            paths: ['/pictures/第$id张.jpg'],
          ),
      ],
      total: 32,
    );
  }

  @override
  Future<List<StashImage>> imagesByIds(List<String> ids) async {
    details.add(List<String>.from(ids));
    if (failNextDetails) {
      failNextDetails = false;
      throw const StashApiException('详情读取失败');
    }
    return [
      for (final id in ids)
        StashImage(
          id: id,
          title: '第$id张.jpg',
          thumbnailUrl: '',
          imageUrl: '',
          width: 640,
          height: 480,
        ),
    ];
  }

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
    findPages.add(page);
    return ImagePage(
      items: [
        for (var id = 32; id >= 1; id--)
          StashImage(
            id: '$id',
            title: '第$id张.jpg',
            thumbnailUrl: '',
            imageUrl: '',
            width: 640,
            height: 480,
          ),
      ],
      total: 32,
    );
  }
}

class _WidgetScan extends ScanController {
  @override
  ScanState build() => const ScanState();
}
