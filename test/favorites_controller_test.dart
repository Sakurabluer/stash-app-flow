import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/shared/providers.dart';

/// Simulates the platform SharedPreferences channel so tests can hold the
/// initial read open and inspect exactly what was persisted.
class _FakePreferencesChannel {
  final Map<String, Object> data = {};
  Completer<void>? readGate;
  int readCalls = 0;

  void install() {
    SharedPreferences.resetStatic();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          (call) async {
            final args = call.arguments is Map
                ? Map<String, dynamic>.from(call.arguments as Map)
                : const <String, dynamic>{};
            switch (call.method) {
              case 'getAll':
                readCalls++;
                final gate = readGate;
                if (gate != null) await gate.future;
                return Map<String, Object>.from(data);
              case 'setString':
              case 'setStringList':
              case 'setBool':
              case 'setInt':
              case 'setDouble':
                data[args['key'] as String] = args['value'] as Object;
                return true;
              case 'remove':
                data.remove(args['key'] as String);
                return true;
              case 'clear':
                data.removeWhere((key, _) => key.startsWith('flutter.'));
                return true;
              default:
                return true;
            }
          },
        );
  }

  void uninstall() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          null,
        );
  }
}

ServerSession _session(String id) => ServerSession(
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

Future<void> _flush() async {
  for (var i = 0; i < 16; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

ProviderContainer _container(StateProvider<ServerSession?> session) {
  return ProviderContainer(
    overrides: [
      activeServerSessionProvider.overrideWith((ref) => ref.watch(session)),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePreferencesChannel prefs;

  setUp(() {
    prefs = _FakePreferencesChannel()..install();
  });

  tearDown(() {
    prefs.uninstall();
    SharedPreferences.resetStatic();
  });

  test('preloaded favorites survive a toggle issued before the initial read', () async {
    prefs.data['flutter.favorite_scene_ids_a'] = ['1', '2'];
    final gate = Completer<void>();
    prefs.readGate = gate;

    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = _container(session);
    addTearDown(container.dispose);
    final subscription = container.listen(favoritesProvider, (_, _) {});
    addTearDown(subscription.close);

    await _flush();
    expect(prefs.readCalls, 1, reason: 'initial read should be in flight');

    final toggle = container.read(favoritesProvider.notifier).toggle('3');
    await _flush();
    // Release the delayed initial read after the user already toggled an item.
    gate.complete();
    await toggle.timeout(const Duration(seconds: 2));
    await _flush();

    expect(
      container.read(favoritesProvider).requireValue,
      {'1', '2', '3'},
      reason: 'queued toggle must start from the loaded favorites, not an empty set',
    );
    final stored = prefs.data['flutter.favorite_scene_ids_a'] as List<dynamic>;
    expect(stored.cast<String>().toSet(), {'1', '2', '3'});

    // Simulate an app restart with the same persisted store.
    SharedPreferences.resetStatic();
    final restartedSession = StateProvider<ServerSession?>(
      (ref) => _session('a'),
    );
    final restarted = _container(restartedSession);
    addTearDown(restarted.dispose);
    final sub2 = restarted.listen(favoritesProvider, (_, _) {});
    addTearDown(sub2.close);
    await _flush();
    expect(restarted.read(favoritesProvider).requireValue, {'1', '2', '3'});
  });

  test('toggle after the initial read completes keeps preloaded items', () async {
    prefs.data['flutter.favorite_scene_ids_a'] = ['1', '2'];
    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = _container(session);
    addTearDown(container.dispose);
    final subscription = container.listen(favoritesProvider, (_, _) {});
    addTearDown(subscription.close);

    await _flush();
    expect(container.read(favoritesProvider).requireValue, {'1', '2'});

    await container.read(favoritesProvider.notifier).toggle('3');
    await _flush();

    expect(container.read(favoritesProvider).requireValue, {'1', '2', '3'});
    final stored = prefs.data['flutter.favorite_scene_ids_a'] as List<dynamic>;
    expect(stored.cast<String>().toSet(), {'1', '2', '3'});
  });

  test('favorites are isolated per server across switches', () async {
    prefs.data['flutter.favorite_scene_ids_a'] = ['1'];
    prefs.data['flutter.favorite_scene_ids_b'] = ['9'];

    final session = StateProvider<ServerSession?>((ref) => _session('a'));
    final container = _container(session);
    addTearDown(container.dispose);
    final subscription = container.listen(favoritesProvider, (_, _) {});
    addTearDown(subscription.close);

    await _flush();
    expect(container.read(favoritesProvider).requireValue, {'1'});
    await container.read(favoritesProvider.notifier).toggle('3');
    await _flush();
    expect(container.read(favoritesProvider).requireValue, {'1', '3'});

    container.read(session.notifier).state = _session('b');
    await _flush();
    expect(container.read(favoritesProvider).requireValue, {'9'});
    await container.read(favoritesProvider.notifier).toggle('5');
    await _flush();
    expect(container.read(favoritesProvider).requireValue, {'9', '5'});

    container.read(session.notifier).state = _session('a');
    await _flush();
    expect(container.read(favoritesProvider).requireValue, {'1', '3'});

    final storedA = prefs.data['flutter.favorite_scene_ids_a'] as List<dynamic>;
    final storedB = prefs.data['flutter.favorite_scene_ids_b'] as List<dynamic>;
    expect(storedA.cast<String>().toSet(), {'1', '3'});
    expect(storedB.cast<String>().toSet(), {'9', '5'});
  });
}
