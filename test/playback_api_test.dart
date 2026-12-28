import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';

void main() {
  late HttpServer server;
  late StashApiClient api;
  late List<Map<String, dynamic>> requests;
  late String Function() responder;

  setUp(() async {
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api = StashApiClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      apiKey: 'test-only',
    );
    responder = () => '{}';
    server.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      requests.add(body);
      request.response.headers.contentType = ContentType.json;
      request.response.write(responder());
      await request.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  test('saveSceneActivity sends mutation and variables', () async {
    responder = () => jsonEncode({
      'data': {'sceneSaveActivity': true},
    });
    final ok = await api.saveSceneActivity(
      id: '42',
      resumeTime: 12.5,
      playDuration: 10.25,
    );
    expect(ok, isTrue);
    final body = requests.single;
    final query = body['query'] as String;
    expect(query, contains('mutation'));
    expect(query, contains('sceneSaveActivity'));
    expect(query, contains(r'$resumeTime'));
    expect(query, contains(r'$playDuration'));
    expect(body['variables'], {
      'id': '42',
      'resumeTime': 12.5,
      'playDuration': 10.25,
    });
  });

  test('saveSceneActivity returns false for false or null data', () async {
    responder = () => jsonEncode({
      'data': {'sceneSaveActivity': false},
    });
    expect(
      await api.saveSceneActivity(id: '1', resumeTime: 1, playDuration: 1),
      isFalse,
    );
    responder = () => jsonEncode({
      'data': {'sceneSaveActivity': null},
    });
    expect(
      await api.saveSceneActivity(id: '1', resumeTime: 1, playDuration: 1),
      isFalse,
    );
  });

  test('saveSceneActivity GraphQL errors are definite failures', () async {
    responder = () => jsonEncode({
      'errors': [
        {'message': 'scene not found'},
      ],
    });
    await expectLater(
      api.saveSceneActivity(id: '1', resumeTime: 1, playDuration: 1),
      throwsA(
        isA<StashApiException>().having(
          (e) => e.requestMayHaveSucceeded,
          'requestMayHaveSucceeded',
          isFalse,
        ),
      ),
    );
  });

  test('saveSceneActivity network error may have succeeded', () async {
    responder = () => 'not json';
    await expectLater(
      api.saveSceneActivity(id: '1', resumeTime: 1, playDuration: 1),
      throwsA(
        isA<StashApiException>().having(
          (e) => e.requestMayHaveSucceeded,
          'requestMayHaveSucceeded',
          isTrue,
        ),
      ),
    );
  });

  test('addScenePlay sends mutation and returns count', () async {
    responder = () => jsonEncode({
      'data': {
        'sceneAddPlay': {
          'count': 3,
          'history': ['2026-01-01T00:00:00Z'],
        },
      },
    });
    final count = await api.addScenePlay('7');
    expect(count, 3);
    final body = requests.single;
    final query = body['query'] as String;
    expect(query, contains('sceneAddPlay'));
    expect(query, contains('count'));
    expect(query, contains('history'));
    expect(body['variables'], {'id': '7'});
  });

  test('addScenePlay GraphQL errors and network errors', () async {
    responder = () => jsonEncode({
      'errors': [
        {'message': 'denied'},
      ],
    });
    await expectLater(
      api.addScenePlay('7'),
      throwsA(
        isA<StashApiException>().having(
          (e) => e.requestMayHaveSucceeded,
          'requestMayHaveSucceeded',
          isFalse,
        ),
      ),
    );
    responder = () => 'bad';
    await expectLater(
      api.addScenePlay('7'),
      throwsA(
        isA<StashApiException>().having(
          (e) => e.requestMayHaveSucceeded,
          'requestMayHaveSucceeded',
          isTrue,
        ),
      ),
    );
  });
}
