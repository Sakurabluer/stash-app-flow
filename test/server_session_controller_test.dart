import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/server/server_session.dart';

class _FakeSecureStorage {
  final Map<String, String> values = {};

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args = call.arguments is Map
                ? Map<String, dynamic>.from(call.arguments as Map)
                : const <String, dynamic>{};
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : values[key];
              case 'write':
                if (key != null) values[key] = args['value'] as String;
                return null;
              case 'delete':
                if (key != null) values.remove(key);
                return null;
              case 'containsKey':
                return key != null && values.containsKey(key);
              case 'readAll':
                return Map<String, String>.from(values);
              case 'deleteAll':
                values.clear();
                return null;
              default:
                return null;
            }
          },
        );
  }

  void uninstall() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
  }
}

SavedServer _saved(String id, String baseUrl) => SavedServer(
  id: id,
  name: id,
  baseUrl: baseUrl,
  version: '0.31.1',
  sceneCount: 1,
  tagCount: 2,
);

Future<void> _flush() async {
  for (var i = 0; i < 16; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late String base;
  late Map<String, String> ids;
  late _FakeSecureStorage secure;
  late Completer<void> bGate;
  late Completer<void> bStarted;

  setUp(() async {
    HttpOverrides.global = null;
    secure = _FakeSecureStorage()..install();
    bGate = Completer<void>();
    bStarted = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      if (request.uri.path.startsWith('/b/')) {
        if (!bStarted.isCompleted) bStarted.complete();
        await bGate.future;
      }
      await request.drain<void>();
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'data': {
            'version': {'version': '0.31.1'},
            'stats': {'scene_count': 1, 'tag_count': 2},
          },
        }),
      );
      await request.response.close();
    });
    final a = _saved(serverIdForUrl('$base/a'), '$base/a');
    final b = _saved(serverIdForUrl('$base/b'), '$base/b');
    final c = _saved(serverIdForUrl('$base/c'), '$base/c');
    ids = {'a': a.id, 'b': b.id, 'c': c.id};
    for (final server in [a, b, c]) {
      secure.values['stash_api_key_${server.id}'] = 'test-only';
    }
    SharedPreferences.setMockInitialValues({
      'servers_v2': jsonEncode([a.toJson(), b.toJson(), c.toJson()]),
      'active_server_id_v2': a.id,
    });
  });

  tearDown(() async {
    if (!bGate.isCompleted) bGate.complete();
    await server.close(force: true);
    secure.uninstall();
    SharedPreferences.resetStatic();
  });

  ProviderContainer newContainer() => ProviderContainer();

  test('deleting a server during a delayed switch keeps the deletion', () async {
    final container = newContainer();
    addTearDown(container.dispose);
    await container.read(serverSessionProvider.future);
    expect(
      container.read(serverSessionProvider).requireValue.servers.map((s) => s.id),
      containsAll([ids['a'], ids['b'], ids['c']]),
    );

    final controller = container.read(serverSessionProvider.notifier);
    final switching = controller.switchServer(ids['b']!);
    await bStarted.future;

    // Delete C while the B switch is still waiting on the network.
    final deleting = controller.deleteServer(ids['c']!);
    await _flush();
    bGate.complete();
    await Future.wait([switching, deleting]);
    await _flush();

    final state = container.read(serverSessionProvider).requireValue;
    expect(state.servers.map((s) => s.id), [ids['a'], ids['b']]);
    expect(state.servers.map((s) => s.id), isNot(contains(ids['c'])));
    expect(state.activeSession?.id, ids['b']);

    final preferences = await SharedPreferences.getInstance();
    final stored = (jsonDecode(preferences.getString('servers_v2')!) as List)
        .map((row) => (row as Map)['id'] as String)
        .toList();
    expect(stored, [ids['a'], ids['b']]);
    expect(preferences.getString('active_server_id_v2'), ids['b']);
    expect(secure.values.containsKey('stash_api_key_${ids['c']}'), isFalse);

    // Restart: persisted list and active server agree.
    SharedPreferences.setMockInitialValues({
      'servers_v2': preferences.getString('servers_v2')!,
      'active_server_id_v2': preferences.getString('active_server_id_v2')!,
    });
    final restarted = newContainer();
    addTearDown(restarted.dispose);
    final restartedState = await restarted.read(
      serverSessionProvider.future,
    );
    expect(restartedState.servers.map((s) => s.id), [ids['a'], ids['b']]);
    expect(restartedState.activeSession?.id, ids['b']);
  });

  test('deleting the active server while switching uses the latest list', () async {
    final container = newContainer();
    addTearDown(container.dispose);
    await container.read(serverSessionProvider.future);

    final controller = container.read(serverSessionProvider.notifier);
    final switching = controller.switchServer(ids['b']!);
    await bStarted.future;
    // Active is still A at this point; delete A while B is loading.
    final deleting = controller.deleteServer(ids['a']!);
    await _flush();
    bGate.complete();
    await Future.wait([switching, deleting]);
    await _flush();

    final state = container.read(serverSessionProvider).requireValue;
    expect(state.servers.map((s) => s.id), [ids['b'], ids['c']]);
    expect(state.activeSession?.id, ids['b']);

    final preferences = await SharedPreferences.getInstance();
    final stored = (jsonDecode(preferences.getString('servers_v2')!) as List)
        .map((row) => (row as Map)['id'] as String)
        .toList();
    expect(stored, [ids['b'], ids['c']]);
    expect(preferences.getString('active_server_id_v2'), ids['b']);
  });

  test('switching and deleting the same target leaves a consistent state', () async {
    final container = newContainer();
    addTearDown(container.dispose);
    await container.read(serverSessionProvider.future);

    final controller = container.read(serverSessionProvider.notifier);
    final switching = controller.switchServer(ids['b']!);
    await bStarted.future;
    final deletingB = controller.deleteServer(ids['b']!);
    await _flush();
    bGate.complete();
    await Future.wait([switching, deletingB]);
    await _flush();

    final state = container.read(serverSessionProvider).requireValue;
    expect(state.servers.map((s) => s.id), [ids['a'], ids['c']]);
    // The active server must always exist in the saved server list.
    expect(state.activeSession, isNotNull);
    expect(state.servers.map((s) => s.id), contains(state.activeSession!.id));
    expect(secure.values.containsKey('stash_api_key_${ids['b']}'), isFalse);
  });
}
