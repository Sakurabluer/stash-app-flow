import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/shared/providers.dart';

void main() {
  test('findScenes sends scene_filter variables for server-side filters', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final bodies = <Map<String, dynamic>>[];
    server.listen((request) async {
      expect(request.headers.value('ApiKey'), 'test-only');
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      bodies.add(body);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'data': {
            'findScenes': {'count': 0, 'scenes': []},
          },
        }),
      );
      await request.response.close();
    });
    final api = StashApiClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      apiKey: 'test-only',
    );
    for (final filter in LibraryFilter.values) {
      await api.findScenes(sceneFilter: librarySceneFilter(filter));
    }
    expect(bodies, hasLength(4));
    expect((bodies[0]['variables'] as Map), isNot(contains('scene_filter')));
    expect(
      ((bodies[1]['variables'] as Map)['scene_filter'] as Map)['play_count'],
      {'value': 0, 'modifier': 'EQUALS'},
    );
    expect(
      ((bodies[2]['variables'] as Map)['scene_filter'] as Map)['resolution'],
      {'value': 'QUAD_HD', 'modifier': 'GREATER_THAN'},
    );
    expect(
      ((bodies[3]['variables'] as Map)['scene_filter'] as Map)['duration'],
      {'value': 3599, 'modifier': 'GREATER_THAN'},
    );
  });
}
