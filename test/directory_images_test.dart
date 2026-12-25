import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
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

DirectoryIndex _snapshot({String folderId = '10'}) => DirectoryIndex(
  videos: {},
  scanRoots: const ['/pictures'],
  updatedAt: DateTime.utc(2026),
  folders: [
    ServerFolder(id: folderId, path: '/pictures'),
    const ServerFolder(id: '11', path: '/pictures/private'),
  ],
);

class _MutableDirectory extends DirectoryController {
  _MutableDirectory(this.initial);
  final DirectoryState initial;

  @override
  DirectoryState build() => initial;

  void update(DirectoryState next) {
    state = next;
  }
}

class _RecordedRequest {
  _RecordedRequest(this.query, this.variables);
  final String query;
  final Map<String, dynamic> variables;
}

class _GraphqlServer {
  _GraphqlServer(this.server, this.requests);
  final HttpServer server;
  final List<_RecordedRequest> requests;

  StashApiClient client(String apiKey) => StashApiClient(
    baseUrl: 'http://127.0.0.1:${server.port}',
    apiKey: apiKey,
  );

  List<_RecordedRequest> matching(String needle) =>
      requests.where((r) => r.query.contains(needle)).toList();

  List<int> indexPages() => [
    for (final request in matching('DirectoryImageIndex'))
      request.variables['page'] as int,
  ];

  Future<void> close() => server.close(force: true);
}

Future<_GraphqlServer> _serveGraphql(
  FutureOr<Map<String, dynamic>> Function(_RecordedRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <_RecordedRequest>[];
  server.listen((request) async {
    final body =
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    final recorded = _RecordedRequest(
      body['query'] as String,
      Map<String, dynamic>.from(body['variables'] as Map? ?? const {}),
    );
    requests.add(recorded);
    final response = await handler(recorded);
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(response));
    await request.response.close();
  });
  return _GraphqlServer(server, requests);
}

Map<String, dynamic> _data(Map<String, dynamic> data) => {'data': data};

Map<String, dynamic> _graphqlError(String message) => {
  'errors': [
    {'message': message},
  ],
};

class _ImageRow {
  const _ImageRow(this.id, this.path);
  final String id;
  final String path;
}

List<_ImageRow> _imageRows() {
  final rows = <_ImageRow>[];
  for (var id = 1; id <= 2001; id++) {
    final key = '$id';
    final String path;
    if (key == '1998') {
      path = '/pictures/Page1.jpg';
    } else if (key == '1999') {
      path = '/pictures/page1.jpg';
    } else if (key == '2000') {
      path = '/pictures/Page2.jpg';
    } else if (key == '2001') {
      path = '/pictures/Page10.jpg';
    } else if (key == '5' || key == '12' || key == '100') {
      path = '/pictures/dup.jpg';
    } else {
      path = '/pictures/IMG_$id.jpg';
    }
    rows.add(_ImageRow(key, path));
  }
  return rows;
}

List<_ImageRow> _shuffledRows() {
  final rows = _imageRows();
  final random = math.Random(202622);
  for (var i = rows.length - 1; i > 0; i--) {
    final j = random.nextInt(i + 1);
    final row = rows[i];
    rows[i] = rows[j];
    rows[j] = row;
  }
  return rows;
}

List<String> _expectedNaturalIds() {
  final ids = <String>['5', '12', '100'];
  for (var id = 1; id <= 1997; id++) {
    if (id == 5 || id == 12 || id == 100) continue;
    ids.add('$id');
  }
  ids.addAll(['1998', '1999', '2000', '2001']);
  return ids;
}

List<_ImageRow> _smallRows(int count) => [
  for (var i = count; i >= 1; i--) _ImageRow('$i', '/pictures/第$i张.jpg'),
];

Map<String, dynamic> _indexData(List<_ImageRow> rows, int page, {int? total}) {
  final start = (page - 1) * 1000;
  final pageRows = start >= rows.length
      ? const <_ImageRow>[]
      : rows.skip(start).take(1000).toList();
  return {
    'findImages': {
      'count': total ?? rows.length,
      'images': [
        for (final row in pageRows)
          {
            'id': row.id,
            'created_at': '',
            'visual_files': [
              {'path': row.path},
            ],
          },
      ],
    },
  };
}

Map<String, dynamic> _detailsData(
  List<String> ids,
  Map<String, String> paths, {
  bool reverse = true,
}) {
  final ordered = reverse ? ids.reversed.toList() : ids;
  return {
    'findImages': {
      'count': ordered.length,
      'images': [
        for (final id in ordered)
          {
            'id': id,
            'title': '',
            'paths': {'thumbnail': '', 'image': ''},
            'visual_files': [
              {
                'path': paths[id] ?? '/pictures/第$id张.jpg',
                'width': 640,
                'height': 480,
              },
            ],
          },
      ],
    },
  };
}

Future<void> _waitFor(
  bool Function() condition, {
  String reason = 'condition',
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'scope uses native folder depth and excludes hidden files within the same file filter',
    () {
      final state = _Directory().build();
      expect(imageScopeFilter(state, (path: '/pictures', recursive: false)), {
        'files_filter': {
          'parent_folder': {
            'value': ['10'],
            'modifier': 'INCLUDES',
            'depth': 0,
          },
        },
      });
      final recursive = imageScopeFilter(
        state.copyWith(hidden: {'/pictures/private'}),
        (path: '/pictures', recursive: true),
      );
      final files = recursive['files_filter'] as Map;
      expect((files['parent_folder'] as Map)['depth'], -1);
      expect((files['AND'] as Map)['NOT'], contains('path'));
      expect(recursive, isNot(contains('NOT')));
    },
  );

  test(
    'union image details, batched counts and natural sorting work across pages',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Map<String, dynamic>>[];
      server.listen((request) async {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        requests.add(body);
        final query = body['query'] as String;
        final variables = body['variables'] as Map;
        Map<String, dynamic> data;
        if (query.contains('DirectoryImageCounts')) {
          data = {
            'scope0': {'count': 32},
            'scope1': {'count': 30},
          };
        } else if (query.contains('DirectoryImageIndex')) {
          data = {
            'findImages': {
              'count': 32,
              'images': [
                for (var i = 32; i >= 1; i--)
                  {
                    'id': '$i',
                    'created_at': '',
                    'visual_files': [
                      {'path': '/pictures/第$i张.jpg'},
                    ],
                  },
              ],
            },
          };
        } else {
          expect(query, contains('... on ImageFile'));
          expect(query, contains('... on VideoFile'));
          final ids = variables['ids'] as List? ?? ['1', '2'];
          data = {
            'findImages': {
              'count': 32,
              'images': [
                for (final id in ids.reversed)
                  {
                    'id': id,
                    'title': '',
                    'visual_files': [
                      {
                        'path': '/pictures/第$id张.jpg',
                        'width': 640,
                        'height': 480,
                      },
                    ],
                  },
              ],
            },
          };
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'data': data}));
        await request.response.close();
      });
      final api = StashApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        apiKey: 'test',
      );
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(api),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const query = (
        path: '/pictures',
        recursive: true,
        byDate: false,
        descending: false,
      );
      final subscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        final counts = await api.imageCounts({'all': {}, 'direct': {}});
        expect(counts, {'all': 32, 'direct': 30});
        final first = await container.read(
          directoryImagesProvider(query).future,
        );
        expect(
          first.items.map((i) => i.id),
          List.generate(30, (i) => '${i + 1}'),
        );
        expect(first.items.first.title, '第1张.jpg');
        expect(first.total, 32);
        await container
            .read(directoryImagesProvider(query).notifier)
            .loadMore();
        final second = container
            .read(directoryImagesProvider(query))
            .requireValue;
        expect(
          second.items.map((i) => i.id),
          List.generate(32, (i) => '${i + 1}'),
        );
        expect(second.hasMore, false);
        expect(
          requests
              .where(
                (r) => (r['query'] as String).contains('DirectoryImageIndex'),
              )
              .length,
          1,
        );
      } finally {
        subscription.close();
        container.dispose();
        await server.close(force: true);
      }
    },
  );

  test(
    'natural sort indexes 2,001 shuffled images in 3 pages and pages details without gaps or duplicates',
    () async {
      final rows = _shuffledRows();
      final paths = {for (final row in rows) row.id: row.path};
      final expected = _expectedNaturalIds();
      expect(expected.toSet().length, 2001);
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      const query = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      final querySubscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        final first = await container.read(
          directoryImagesProvider(query).future,
        );
        expect(server.indexPages(), [1, 2, 3]);
        expect(first.total, 2001);
        expect(first.ids, expected);
        expect(first.items.map((item) => item.id), expected.take(30));
        expect(first.items.first.title, 'dup.jpg');
        expect(first.hasMore, true);

        final controller = container.read(
          directoryImagesProvider(query).notifier,
        );
        var batches = 1;
        while (container
                .read(directoryImagesProvider(query))
                .requireValue
                .hasMore ||
            container
                    .read(directoryImagesProvider(query))
                    .requireValue
                    .items
                    .length <
                2001) {
          await controller.loadMore();
          batches++;
          if (batches > 70) fail('loadMore did not consume all pages');
        }
        final all = container.read(directoryImagesProvider(query)).requireValue;
        final loaded = all.items.map((item) => item.id).toList();
        expect(loaded.length, 2001);
        expect(loaded.toSet().length, 2001);
        expect(loaded, expected);
        expect(loaded.take(30), expected.take(30));
        expect(loaded.sublist(990, 1020), expected.sublist(990, 1020));
        expect(loaded.sublist(1970), expected.sublist(1970));
        expect(all.total, 2001);
        expect(all.offset, 2001);
        expect(all.hasMore, false);
        expect(server.indexPages(), [1, 2, 3]);
      } finally {
        querySubscription.close();
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'switching direction reuses the held sorted index for the same scope',
    () async {
      final rows = _shuffledRows();
      final paths = {for (final row in rows) row.id: row.path};
      final expected = _expectedNaturalIds();
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      const ascending = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      const descending = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: true,
      );
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      final ascSubscription = container.listen(
        directoryImagesProvider(ascending),
        (_, _) {},
      );
      try {
        final asc = await container.read(
          directoryImagesProvider(ascending).future,
        );
        expect(server.indexPages(), [1, 2, 3]);
        expect(asc.total, 2001);
        expect(asc.items.map((item) => item.id), expected.take(30));

        // A new controller for descending mode must reuse the same held index.
        final descSubscription = container.listen(
          directoryImagesProvider(descending),
          (_, _) {},
        );
        final desc = await container.read(
          directoryImagesProvider(descending).future,
        );
        expect(server.indexPages(), [1, 2, 3]);
        expect(desc.total, 2001);
        expect(desc.items.map((item) => item.id), expected.reversed.take(30));
        descSubscription.close();

        ascSubscription.close();
        final ascAgainSubscription = container.listen(
          directoryImagesProvider(ascending),
          (_, _) {},
        );
        final ascAgain = await container.read(
          directoryImagesProvider(ascending).future,
        );
        expect(server.indexPages(), [1, 2, 3]);
        expect(ascAgain.items.map((item) => item.id), expected.take(30));
        ascAgainSubscription.close();
      } finally {
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'both directions registered on one container share the sorted index',
    () async {
      final rows = _shuffledRows();
      final paths = {for (final row in rows) row.id: row.path};
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const ascending = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      const descending = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: true,
      );
      final ascSubscription = container.listen(
        directoryImagesProvider(ascending),
        (_, _) {},
      );
      final descSubscription = container.listen(
        directoryImagesProvider(descending),
        (_, _) {},
      );
      try {
        final expected = _expectedNaturalIds();
        final results = await Future.wait([
          container.read(directoryImagesProvider(ascending).future),
          container.read(directoryImagesProvider(descending).future),
        ]);
        expect(server.indexPages(), [1, 2, 3]);
        expect(results[0].items.map((item) => item.id), expected.take(30));
        expect(
          results[1].items.map((item) => item.id),
          expected.reversed.take(30),
        );
      } finally {
        ascSubscription.close();
        descSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'switching query without an explicit page holder keeps the order alive in one turn',
    () async {
      final rows = _smallRows(32);
      final paths = {for (final row in rows) row.id: row.path};
      final server = await _serveGraphql((request) {
        if (request.query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (request.query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: ${request.query}');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const ascending = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      const descending = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: true,
      );
      var ascSubscription = container.listen(
        directoryImagesProvider(ascending),
        (_, _) {},
      );
      try {
        final asc = await container.read(
          directoryImagesProvider(ascending).future,
        );
        expect(server.indexPages(), [1]);
        ascSubscription.close();
        ascSubscription = container.listen(
          directoryImagesProvider(descending),
          (_, _) {},
        );
        final desc = await container.read(
          directoryImagesProvider(descending).future,
        );
        expect(server.indexPages(), [1]);
        expect(desc.items.map((item) => item.id), [
          for (var id = 32; id > 2; id--) '$id',
        ]);
        expect(asc.total, 32);
      } finally {
        ascSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'details failure is retried without refetching the sorted index',
    () async {
      final rows = _shuffledRows();
      final paths = {for (final row in rows) row.id: row.path};
      var detailRequests = 0;
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (query.contains('DirectoryImageDetails')) {
          detailRequests++;
          if (detailRequests == 1) {
            return _graphqlError('详情读取失败');
          }
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      const query = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      final querySubscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        await expectLater(
          container.read(directoryImagesProvider(query).future),
          throwsA(
            isA<StashApiException>().having(
              (error) => error.message,
              'message',
              contains('详情读取失败'),
            ),
          ),
        );
        expect(server.indexPages(), [1, 2, 3]);
        expect(detailRequests, 1);
        expect(container.read(directoryImagesProvider(query)).hasError, true);

        await container.read(directoryImagesProvider(query).notifier).retry();
        final recovered = await container.read(
          directoryImagesProvider(query).future,
        );
        expect(server.indexPages(), [1, 2, 3]);
        expect(detailRequests, 2);
        expect(
          recovered.items.map((item) => item.id),
          _expectedNaturalIds().take(30),
        );
        expect(recovered.total, 2001);
      } finally {
        querySubscription.close();
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'loadMore details failure is retried without refetching the sorted index',
    () async {
      final rows = _smallRows(65);
      final paths = {for (final row in rows) row.id: row.path};
      var detailCalls = 0;
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (query.contains('DirectoryImageDetails')) {
          detailCalls++;
          if (detailCalls == 2) {
            return _graphqlError('第二页详情读取失败');
          }
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      const query = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      final querySubscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        final first = await container.read(
          directoryImagesProvider(query).future,
        );
        expect(server.indexPages(), [1]);
        expect(first.items.map((item) => item.id), [
          for (var id = 1; id <= 30; id++) '$id',
        ]);
        expect(first.hasMore, true);
        expect(detailCalls, 1);

        final controller = container.read(
          directoryImagesProvider(query).notifier,
        );
        await controller.loadMore();
        final failed = container
            .read(directoryImagesProvider(query))
            .requireValue;
        expect(failed.items.length, 30);
        expect(failed.offset, 30);
        expect(failed.hasMore, true);
        expect(failed.loadingMore, false);
        expect(failed.error, contains('第二页详情读取失败'));
        expect(server.indexPages(), [1], reason: 'loadMore 失败不应重拉索引');
        expect(detailCalls, 2);

        await controller.loadMore();
        final retried = container
            .read(directoryImagesProvider(query))
            .requireValue;
        expect(retried.items.map((item) => item.id), [
          for (var id = 1; id <= 60; id++) '$id',
        ]);
        expect(retried.offset, 60);
        expect(retried.hasMore, true);
        expect(retried.error, isNull);
        expect(server.indexPages(), [1], reason: '重试详情不应重拉索引');
        expect(detailCalls, 3);

        await controller.loadMore();
        final all = container.read(directoryImagesProvider(query)).requireValue;
        expect(all.items.map((item) => item.id), [
          for (var id = 1; id <= 65; id++) '$id',
        ]);
        expect(all.offset, 65);
        expect(all.hasMore, false);
        expect(server.indexPages(), [1], reason: '跨页完成仍复用同一索引');
        expect(detailCalls, 4);
      } finally {
        querySubscription.close();
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'index page failure is retried once with a complete new index round',
    () async {
      final rows = _shuffledRows();
      final paths = {for (final row in rows) row.id: row.path};
      var pageTwoAttempts = 0;
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          final page = request.variables['page'] as int;
          if (page == 2 && pageTwoAttempts++ == 0) {
            return _graphqlError('索引第二页失败');
          }
          return _data(_indexData(rows, page));
        }
        if (query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      const query = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      final querySubscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        await expectLater(
          container.read(directoryImagesProvider(query).future),
          throwsA(
            isA<StashApiException>().having(
              (error) => error.message,
              'message',
              contains('索引第二页失败'),
            ),
          ),
        );
        expect(server.indexPages(), [1, 2]);
        expect(container.read(directoryImagesProvider(query)).hasError, true);
        expect(
          container.read(directoryImageOrderProvider(scope)).hasError,
          true,
        );

        await container.read(directoryImagesProvider(query).notifier).retry();
        final recovered = await container.read(
          directoryImagesProvider(query).future,
        );
        expect(server.indexPages(), [1, 2, 1, 2, 3]);
        expect(
          recovered.items.map((item) => item.id),
          _expectedNaturalIds().take(30),
        );
        expect(recovered.total, 2001);
        await pumpEventQueue(times: 100);
        expect(server.indexPages(), [1, 2, 1, 2, 3]);
      } finally {
        querySubscription.close();
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'an empty index page before reaching total reports changed image data',
    () async {
      final rows = _shuffledRows();
      var failed = false;
      final server = await _serveGraphql((request) {
        if (!request.query.contains('DirectoryImageIndex')) {
          fail('unexpected query: ${request.query}');
        }
        final page = request.variables['page'] as int;
        if (page == 2 && !failed) {
          failed = true;
          return _data(_indexData(const [], page, total: 2001));
        }
        return _data(_indexData(rows, page));
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      try {
        await expectLater(
          container.read(directoryImageOrderProvider(scope).future),
          throwsA(
            isA<StashApiException>().having(
              (error) => error.message,
              'message',
              contains('图片数据发生变化，请刷新重试'),
            ),
          ),
        );
        expect(server.indexPages(), [1, 2]);
        expect(
          container.read(directoryImageOrderProvider(scope)).hasError,
          true,
        );

        container.invalidate(directoryImageOrderProvider(scope));
        final recovered = await container.read(
          directoryImageOrderProvider(scope).future,
        );
        expect(server.indexPages(), [1, 2, 1, 2, 3]);
        expect(recovered, _expectedNaturalIds());
      } finally {
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'order index is invalidated by server session, hidden roots, and snapshot changes',
    () async {
      final rows = _smallRows(32);
      final paths = {for (final row in rows) row.id: row.path};
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          return _data(_indexData(rows, request.variables['page'] as int));
        }
        if (query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, paths));
        }
        fail('unexpected query: $query');
      });
      final apiA = server.client('key-a');
      final apiB = server.client('key-b');
      final session = StateProvider<StashApiClient?>((ref) => apiA);
      final initial = DirectoryState(loading: false, index: _snapshot());
      final directory = _MutableDirectory(initial);
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWith((ref) => ref.watch(session)),
          directoryProvider.overrideWith(() => directory),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      try {
        final initialIds = await container.read(
          directoryImageOrderProvider(scope).future,
        );
        expect(initialIds, [for (var id = 1; id <= 32; id++) '$id']);
        expect(server.indexPages(), [1]);
        expect(
          (server.requests.first.variables['scope'] as Map)['files_filter'],
          {
            'parent_folder': {
              'value': ['10'],
              'modifier': 'INCLUDES',
              'depth': 0,
            },
          },
        );

        // Only loading changes: the sorted index must be kept.
        directory.update(initial.copyWith(loading: true, loaded: 0, total: 0));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(server.indexPages(), [1]);

        // Only pinned changes: still kept.
        directory.update(initial.copyWith(pinned: {'/pictures/sub'}));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(server.indexPages(), [1]);

        // Hid a subdirectory: refetch with the hidden exclusion filter.
        directory.update(initial.copyWith(hidden: {'/pictures/private'}));
        await _waitFor(
          () => server.indexPages().length == 2,
          reason: 'hidden change to refetch the order index',
        );
        final hiddenFilter =
            (server.requests.last.variables['scope'] as Map)['files_filter']
                as Map;
        expect(hiddenFilter['parent_folder'], {
          'value': ['10'],
          'modifier': 'INCLUDES',
          'depth': 0,
        });
        expect(((hiddenFilter['AND'] as Map)['NOT'] as Map)['parent_folder'], {
          'value': ['11'],
          'modifier': 'INCLUDES',
          'depth': -1,
        });
        await container.read(directoryImageOrderProvider(scope).future);
        expect(server.indexPages(), [1, 1]);

        // New snapshot object with a changed folder id: refetch with new filter.
        directory.update(
          DirectoryState(
            loading: false,
            index: _snapshot(folderId: '20'),
            hidden: const {'/pictures/private'},
          ),
        );
        await _waitFor(
          () => server.indexPages().length == 3,
          reason: 'snapshot change to refetch the order index',
        );
        final snapshotFilter =
            (server.requests.last.variables['scope'] as Map)['files_filter']
                as Map;
        expect(snapshotFilter['parent_folder'], {
          'value': ['20'],
          'modifier': 'INCLUDES',
          'depth': 0,
        });
        await container.read(directoryImageOrderProvider(scope).future);
        expect(server.indexPages(), [1, 1, 1]);

        // Switching the API client (server session): refetch.
        container.read(session.notifier).state = apiB;
        await _waitFor(
          () => server.indexPages().length == 4,
          reason: 'server session change to refetch the order index',
        );
        await container.read(directoryImageOrderProvider(scope).future);
        expect(server.indexPages(), [1, 1, 1, 1]);
        final serverIds = await container.read(
          directoryImageOrderProvider(scope).future,
        );
        expect(serverIds, [for (var id = 1; id <= 32; id++) '$id']);
      } finally {
        orderSubscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'byDate sorting uses server-side findImages paging instead of the index',
    () async {
      final rows = _smallRows(65);
      final details = <String>[];
      final server = await _serveGraphql((request) {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          fail('byDate must not request DirectoryImageIndex');
        }
        if (query.contains('DirectoryImageDetails')) {
          fail('byDate must not request DirectoryImageDetails');
        }
        expect(query, contains('FindImages'));
        details.add(jsonEncode(request.variables));
        final page = (request.variables['filter'] as Map)['page'] as int;
        final start = (page - 1) * 30;
        final items = rows.skip(start).take(30).toList();
        return _data({
          'findImages': {
            'count': 65,
            'images': [
              for (final row in items)
                {
                  'id': row.id,
                  'title': '',
                  'paths': {'thumbnail': '', 'image': ''},
                  'visual_files': [
                    {'path': row.path, 'width': 640, 'height': 480},
                  ],
                },
            ],
          },
        });
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const query = (
        path: '/pictures',
        recursive: false,
        byDate: true,
        descending: true,
      );
      final subscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        final first = await container.read(
          directoryImagesProvider(query).future,
        );
        expect(first.total, 65);
        expect(first.items.length, 30);
        expect(first.items.first.id, '65');
        expect(first.hasMore, true);
        final controller = container.read(
          directoryImagesProvider(query).notifier,
        );
        await controller.loadMore();
        await controller.loadMore();
        final all = container.read(directoryImagesProvider(query)).requireValue;
        expect(all.items.length, 65);
        expect(all.items.map((item) => item.id), [
          for (var id = 65; id >= 1; id--) '$id',
        ]);
        expect(all.hasMore, false);
        final variables = [
          for (final raw in details) jsonDecode(raw) as Map<String, dynamic>,
        ];
        expect(variables.length, 3);
        expect(
          [for (final v in variables) ((v['filter'] as Map)['page'] as int)],
          [1, 2, 3],
        );
        for (final v in variables) {
          final filter = v['filter'] as Map;
          expect(filter['sort'], 'created_at');
          expect(filter['direction'], 'DESC');
          expect(filter['per_page'], 30);
          expect((v['image_filter'] as Map)['files_filter'], {
            'parent_folder': {
              'value': ['10'],
              'modifier': 'INCLUDES',
              'depth': 0,
            },
          });
        }
        expect(server.matching('DirectoryImageIndex'), isEmpty);
        expect(server.matching('DirectoryImageDetails'), isEmpty);
      } finally {
        subscription.close();
        container.dispose();
        await server.close();
      }
    },
  );

  test(
    'disposing listeners during an in-flight index page stops later page requests',
    () async {
      final rows = _smallRows(2500);
      final firstPageStarted = Completer<void>();
      final releaseFirstPage = Completer<void>();
      final server = await _serveGraphql((request) async {
        final query = request.query;
        if (query.contains('DirectoryImageIndex')) {
          final page = request.variables['page'] as int;
          if (page == 1) {
            firstPageStarted.complete();
            await releaseFirstPage.future;
          }
          return _data(_indexData(rows, page));
        }
        if (query.contains('DirectoryImageDetails')) {
          final ids = List<String>.from(
            (request.variables['ids'] as List?) ?? const [],
          );
          return _data(_detailsData(ids, const {}));
        }
        fail('unexpected query: $query');
      });
      final container = ProviderContainer(
        overrides: [
          stashApiProvider.overrideWithValue(server.client('test')),
          directoryProvider.overrideWith(_Directory.new),
        ],
      );
      const scope = (path: '/pictures', recursive: false);
      const query = (
        path: '/pictures',
        recursive: false,
        byDate: false,
        descending: false,
      );
      final orderSubscription = container.listen(
        directoryImageOrderProvider(scope),
        (_, _) {},
      );
      final querySubscription = container.listen(
        directoryImagesProvider(query),
        (_, _) {},
      );
      try {
        await firstPageStarted.future.timeout(const Duration(seconds: 5));
        expect(server.indexPages(), [1]);

        querySubscription.close();
        orderSubscription.close();
        container.dispose();
        releaseFirstPage.complete();

        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(server.indexPages(), [1]);
        expect(server.matching('DirectoryImageDetails'), isEmpty);
      } finally {
        if (!releaseFirstPage.isCompleted) releaseFirstPage.complete();
        try {
          querySubscription.close();
        } catch (_) {}
        try {
          orderSubscription.close();
        } catch (_) {}
        container.dispose();
        await server.close();
      }
    },
  );
}
