import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/home/home_screen.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _Scan extends ScanController {
  @override
  ScanState build() => const ScanState();
}

Scene _scene(String id) => Scene.fromJson({
  'id': id,
  'title': '随机视频 $id',
  'files': [
    {
      'basename': '$id.mp4',
      'path': '/media/$id.mp4',
      'duration': 120,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

ServerSession _session() => const ServerSession(
  server: SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://a.test',
    version: '0.31.1',
    sceneCount: 3,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

Widget _home({
  required List<Scene> recommended,
  List<Scene> recent = const [],
  Scene? featured,
}) => ProviderScope(
  overrides: [
    activeServerSessionProvider.overrideWith((ref) => _session()),
    scanProvider.overrideWith(_Scan.new),
    recentScenesProvider.overrideWith(
      (ref) async => ScenePage(items: recent, total: recent.length),
    ),
    recommendedScenesProvider.overrideWith(
      (ref) async => ScenePage(items: recommended, total: recommended.length),
    ),
    continueWatchingProvider.overrideWith((ref) async => const <Scene>[]),
    featuredSceneProvider.overrideWith((ref) async => featured),
  ],
  child: MaterialApp(theme: buildStashTheme(), home: const HomeScreen()),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('home hero rotates recommended scenes every 5 seconds', (
    tester,
  ) async {
    final scenes = [_scene('a'), _scene('b'), _scene('c')];
    await tester.pumpWidget(_home(recommended: scenes));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('a'), findsWidgets);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('b'), findsWidgets);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('c'), findsWidgets);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('a'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('home hero transition animates progressively then drops old card', (
    tester,
  ) async {
    final scenes = [_scene('a'), _scene('b'), _scene('c')];
    await tester.pumpWidget(_home(recommended: scenes));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('a'), findsWidgets);
    final incoming = find.byKey(const ValueKey('hero-incoming'));
    expect(
      find.descendant(of: incoming, matching: find.text('a')),
      findsOneWidget,
    );

    // 计时触发切换的瞬间，新旧卡片同时在树中，新卡片已可展示。
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('b'), findsWidgets);
    expect(find.text('a'), findsWidgets);
    expect(incoming, findsOneWidget);
    expect(
      find.descendant(of: incoming, matching: find.text('b')),
      findsOneWidget,
    );
    final outgoing = find.byKey(const ValueKey('hero-outgoing'));
    expect(outgoing, findsOneWidget);
    expect(
      find.descendant(of: outgoing, matching: find.text('a')),
      findsOneWidget,
    );
    expect(tester.widget<IgnorePointer>(outgoing).ignoring, isTrue);
    expect(
      find.descendant(of: outgoing, matching: find.byType(ExcludeSemantics)),
      findsWidgets,
    );

    // 推进约半程，过渡处于中间状态而非瞬间完成。
    await tester.pump(const Duration(milliseconds: 260));
    final opacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('hero-outgoing-fade')),
    );
    expect(opacity.opacity, greaterThan(0));
    expect(opacity.opacity, lessThan(1));
    expect(find.text('a'), findsWidgets);
    expect(
      find.descendant(of: incoming, matching: find.text('b')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: outgoing, matching: find.text('a')),
      findsOneWidget,
    );

    // 超过动画时长后旧卡片移出树，只剩新卡片。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(const ValueKey('hero-outgoing')), findsNothing);
    expect(
      find.descendant(of: incoming, matching: find.text('b')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: incoming, matching: find.text('a')),
      findsNothing,
    );
    expect(find.text('b'), findsWidgets);

    // 静止时后方预览层不可点击、不进入语义树。
    final preview = find.byKey(const ValueKey('hero-preview'));
    expect(preview, findsOneWidget);
    final previewIgnore = find
        .ancestor(of: preview, matching: find.byType(IgnorePointer))
        .first;
    expect(tester.widget<IgnorePointer>(previewIgnore).ignoring, isTrue);
    expect(
      find.ancestor(of: preview, matching: find.byType(ExcludeSemantics)),
      findsWidgets,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('home hero skips transition when animations are disabled', (
    tester,
  ) async {
    final scenes = [_scene('a'), _scene('b')];
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _home(recommended: scenes),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('a'), findsWidgets);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('b'), findsWidgets);
    expect(find.byKey(const ValueKey('hero-outgoing')), findsNothing);
    expect(find.byKey(const ValueKey('hero-incoming')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('home hero stays on a single fallback scene without rotating', (
    tester,
  ) async {
    await tester.pumpWidget(_home(recommended: const [], recent: [_scene('r')]));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('r'), findsWidgets);

    await tester.pump(const Duration(seconds: 10));
    expect(find.text('r'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
