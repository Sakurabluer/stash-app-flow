import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/app/app.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/core/app_info.dart';
import 'package:stash_mobile/core/cache/image_cache_service.dart';
import 'package:stash_mobile/core/errors.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/core/settings/app_settings.dart';
import 'package:stash_mobile/features/directories/directory_images.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/features/settings/settings_screen.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

import 'dart:io';
import 'dart:math' as math;

class _Server extends ServerSessionController {
  @override
  Future<ServerConnectionState> build() async => const ServerConnectionState(
    servers: [
      SavedServer(
        id: 'test',
        name: '家庭媒体库',
        baseUrl: 'http://test',
        version: '0.31.1',
        sceneCount: 12,
        tagCount: 3,
      ),
    ],
    activeSession: ServerSession(
      server: SavedServer(
        id: 'test',
        name: '家庭媒体库',
        baseUrl: 'http://test',
        version: '0.31.1',
        sceneCount: 12,
        tagCount: 3,
      ),
      apiKey: 'test-only',
    ),
  );
}

class _Scan extends ScanController {
  @override
  ScanState build() => const ScanState();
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

class _Images extends DirectoryImagesController {
  @override
  Future<DirectoryImagesState> build(DirectoryImageQuery arg) async =>
      const DirectoryImagesState(items: [], total: 0, offset: 0);
}

class _Library extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    items: [],
    total: 0,
    page: 1,
    isLoadingMore: false,
    sort: 'created_at',
    direction: 'DESC',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  test('app version constants match pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*(\S+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull);
    expect(match!.group(1), '$appVersion+$appBuildNumber');
  });

  test('font scale normalization rejects invalid values', () {
    expect(normalizeAppFontScale(null), 1.0);
    expect(normalizeAppFontScale('1.15'), 1.0);
    expect(normalizeAppFontScale(double.nan), 1.0);
    expect(normalizeAppFontScale(double.infinity), 1.0);
    expect(normalizeAppFontScale(2.0), 1.0);
    expect(normalizeAppFontScale(1.15), 1.15);
    expect(normalizeAppFontScale(1.3), 1.3);
  });

  test('font scale loads from storage and persists changes', () async {
    SharedPreferences.setMockInitialValues({appFontScaleKey: 1.3});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(appFontScaleProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(appFontScaleProvider), 1.3);

    await container.read(appFontScaleProvider.notifier).setScale(1.15);
    expect(container.read(appFontScaleProvider), 1.15);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble(appFontScaleKey), 1.15);
  });

  test('font scale falls back to standard on corrupt stored value', () async {
    SharedPreferences.setMockInitialValues({appFontScaleKey: 'huge'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(appFontScaleProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(appFontScaleProvider), 1.0);
  });

  test('auto play next defaults off, loads and persists changes', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(playerAutoPlayNextProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerAutoPlayNextProvider), isFalse);

    await container.read(playerAutoPlayNextProvider.notifier).setEnabled(true);
    expect(container.read(playerAutoPlayNextProvider), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(playerAutoPlayNextKey), isTrue);

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    final restoredSub = restored.listen(
      playerAutoPlayNextProvider,
      (_, _) {},
    );
    addTearDown(restoredSub.close);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(restored.read(playerAutoPlayNextProvider), isTrue);
  });

  test('auto play next ignores corrupt value and user choice wins', () async {
    SharedPreferences.setMockInitialValues({playerAutoPlayNextKey: 'yes'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(playerAutoPlayNextProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerAutoPlayNextProvider), isFalse);
  });

  test('image cache clear runs disk clear and reports failure', () async {
    var called = 0;
    final ok = await clearStashImageCache(clearDisk: () async => called++);
    expect(ok.diskCleared, isTrue);
    expect(ok.error, isNull);
    expect(called, 1);

    final failed = await clearStashImageCache(
      clearDisk: () async => throw StateError('disk locked'),
    );
    expect(failed.diskCleared, isFalse);
    expect(failed.error, contains('disk locked'));
  });

  test('friendlyError strips Dart prefixes but keeps Chinese messages', () {
    expect(friendlyError(StateError('offline')), 'offline');
    expect(friendlyError(Exception('无法连接 Stash Server')), '无法连接 Stash Server');
    expect(friendlyError(null), '发生未知错误');
  });

  testWidgets(
    'settings exposes appearance, cache, about and persists font scale',
    (tester) async {
      var clearCalls = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            serverSessionProvider.overrideWith(_Server.new),
            scanProvider.overrideWith(_Scan.new),
            directoryProvider.overrideWith(_Directory.new),
            directoryImagesProvider.overrideWith(_Images.new),
            libraryProvider.overrideWith(_Library.new),
            imageCacheClearerProvider.overrideWithValue(() async {
              clearCalls++;
              return const ImageCacheClearResult(diskCleared: true);
            }),
          ],
          child: MaterialApp(
            theme: buildStashTheme(),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('外观'), findsOneWidget);
      expect(find.text('字体大小'), findsOneWidget);
      expect(find.text('清理图片缓存'), findsOneWidget);
      expect(find.text('关于'), findsNothing);
      await tester.scrollUntilVisible(find.text(appVersionLabel), 200);
      expect(find.text('关于'), findsOneWidget);
      expect(find.text(appVersionLabel), findsOneWidget);
      await tester.scrollUntilVisible(find.text('清理图片缓存'), -200);

      await tester.tap(find.text('清理图片缓存'));
      await tester.pumpAndSettle();
      expect(clearCalls, 1);
      expect(find.text('图片缓存已清理'), findsOneWidget);

      await tester.ensureVisible(find.text('字体大小'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('字体大小'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('大'));
      await tester.pumpAndSettle();
      expect(find.text('大'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble(appFontScaleKey), 1.15);

      await tester.scrollUntilVisible(find.text('隐私说明'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('隐私说明'));
      await tester.pumpAndSettle();
      expect(find.textContaining('不运营后端服务'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings fits narrow screen with large font scale', (
    tester,
  ) async {
    tester.view.reset();
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverSessionProvider.overrideWith(_Server.new),
          appFontScaleProvider.overrideWith(_FixedScale.new),
        ],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: SettingsScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('app applies stored font scale inside MaterialApp builder', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({appFontScaleKey: 1.3});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverSessionProvider.overrideWith(_Server.new),
          scanProvider.overrideWith(_Scan.new),
          directoryProvider.overrideWith(_Directory.new),
          directoryImagesProvider.overrideWith(_Images.new),
          libraryProvider.overrideWith(_Library.new),
          recentScenesProvider.overrideWith(
            (ref) async => const ScenePage(items: [], total: 0),
          ),
          recommendedScenesProvider.overrideWith(
            (ref) async => const ScenePage(items: [], total: 0),
          ),
          continueWatchingProvider.overrideWith((ref) async => const <Scene>[]),
          featuredSceneProvider.overrideWith((ref) async => null),
        ],
        child: const StashApp(),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    final context = tester.element(find.byType(NavigationBar));
    expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
  });
  testWidgets('cache clear failure resets loading state and allows retry', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverSessionProvider.overrideWith(_Server.new),
          appFontScaleProvider.overrideWith(_FixedScale.new),
          imageCacheClearerProvider.overrideWithValue(() async {
            calls++;
            if (calls == 1) throw StateError('disk locked');
            return const ImageCacheClearResult(diskCleared: true);
          }),
        ],
        child: MaterialApp(
          theme: buildStashTheme(),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('清理图片缓存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('清理图片缓存失败'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.text('清理图片缓存'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('图片缓存已清理'), findsOneWidget);
  });

  test('light theme secondary text and danger contrast meet 4.5:1', () {
    double luminance(Color c) {
      double channel(double v) => v <= 0.03928
          ? v / 12.92
          : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * channel(c.r) +
          0.7152 * channel(c.g) +
          0.0722 * channel(c.b);
    }

    double contrast(Color a, Color b) {
      final la = luminance(a);
      final lb = luminance(b);
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    const tokens = StashTokens.light;
    for (final bg in [tokens.background, tokens.surface]) {
      expect(contrast(tokens.text, bg), greaterThanOrEqualTo(4.5));
      expect(contrast(tokens.textSecondary, bg), greaterThanOrEqualTo(4.5));
      expect(contrast(tokens.textTertiary, bg), greaterThanOrEqualTo(4.5));
      expect(contrast(tokens.danger, bg), greaterThanOrEqualTo(4.5));
    }
  });

  test('user font scale choice wins over late initial load', () async {
    SharedPreferences.setMockInitialValues({appFontScaleKey: 1.0});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(appFontScaleProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(appFontScaleProvider.notifier).setScale(1.3);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(appFontScaleProvider), 1.3);
  });
}

class _FixedScale extends AppFontScaleController {
  @override
  double build() => 1.3;
}
