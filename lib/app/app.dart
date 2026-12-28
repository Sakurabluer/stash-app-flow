import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/server/server_session.dart';
import '../core/settings/app_settings.dart';
import '../features/favorites/favorites_screen.dart';
import '../features/home/home_screen.dart';
import '../features/library/library_screen.dart';
import '../features/directories/directory_providers.dart';
import '../features/directories/directory_screen.dart';
import '../features/scanning/scan_provider.dart';
import '../features/onboarding/connect_screen.dart';
import '../features/player/playback_queue.dart';
import '../features/player/player_screen.dart';
import '../features/scene_detail/scene_detail_screen.dart';
import '../features/search/search_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/tags/tag_browsing_screens.dart';
import '../shared/models/scene.dart';
import 'theme.dart';

class StashApp extends ConsumerWidget {
  const StashApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep scan state alive without rebuilding MaterialApp on every poll or
    // progress tick.
    ref.listen(scanProvider, (_, _) {});
    ref.watch(directoryWarmupProvider);
    return MaterialApp.router(
      title: 'Stash Flow',
      debugShowCheckedModeBanner: false,
      theme: buildStashTheme(),
      routerConfig: ref.watch(routerConfigProvider),
      builder: (context, child) =>
          _FontScaleScope(child: child ?? const SizedBox.shrink()),
    );
  }
}

/// 在 MaterialApp 内部叠加应用字体倍率，避免切换字号时重建路由。
class _FontScaleScope extends ConsumerWidget {
  const _FontScaleScope({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final factor = ref.watch(appFontScaleProvider);
    if (factor == 1.0) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: _CombinedTextScaler(media.textScaler, factor),
      ),
      child: child,
    );
  }
}

class _CombinedTextScaler extends TextScaler {
  const _CombinedTextScaler(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => base.scale(1.0) * factor;

  @override
  TextScaler clamp({
    double minScaleFactor = 0,
    double maxScaleFactor = double.infinity,
  }) => _CombinedTextScaler(
    base.clamp(
      minScaleFactor: minScaleFactor / factor,
      maxScaleFactor: maxScaleFactor / factor,
    ),
    factor,
  );

  @override
  bool operator ==(Object other) =>
      other is _CombinedTextScaler &&
      other.base == base &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}

final routerProvider = Provider<GoRouter>((ref) {
  final connection = ref.watch(serverSessionProvider);
  final router = GoRouter(
    initialLocation: '/home',
    redirect: (context, state) {
      final loading = connection.isLoading;
      final connected = connection.asData?.value.activeSession != null;
      final location = state.matchedLocation;
      if (loading) return location == '/loading' ? null : '/loading';
      if (!connected) return location == '/connect' ? null : '/connect';
      if (location == '/connect' || location == '/loading') return '/home';
      return null;
    },
    routes: [
      GoRoute(
        path: '/directories',
        redirect: (_, state) => directoryLocation(
          state.uri.queryParameters['path'] ?? '/',
          sceneId: state.uri.queryParameters['scene'],
        ),
      ),
      GoRoute(path: '/search', builder: (_, _) => const SearchScreen()),
      GoRoute(
        path: '/browse/directory',
        builder: (_, state) => DirectoryScreen(
          path: state.uri.queryParameters['path'],
          sceneId: state.uri.queryParameters['scene'],
          standalone: true,
        ),
      ),
      GoRoute(
        path: '/browse/contents',
        builder: (_, state) => DirectoryScreen(
          path: state.uri.queryParameters['path'],
          recursive: true,
          images: state.uri.queryParameters['type'] == 'images',
          standalone: true,
        ),
      ),
      GoRoute(path: '/loading', builder: (_, _) => const _LoadingScreen()),
      GoRoute(path: '/connect', builder: (_, _) => const ConnectScreen()),
      GoRoute(
        path: '/servers/add',
        builder: (_, _) => const ConnectScreen(isAdding: true),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                builder: (_, _) => const LibraryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/favorites',
                builder: (_, _) => const FavoritesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/all',
                builder: (_, _) => const DirectoryScreen(),
                routes: [
                  GoRoute(
                    path: 'directory',
                    builder: (_, state) => DirectoryScreen(
                      path: state.uri.queryParameters['path'],
                      sceneId: state.uri.queryParameters['scene'],
                    ),
                  ),
                  GoRoute(
                    path: 'contents',
                    builder: (_, state) => DirectoryScreen(
                      path: state.uri.queryParameters['path'],
                      recursive: true,
                      images: state.uri.queryParameters['type'] == 'images',
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/scenes/:id',
        builder: (_, state) => SceneDetailScreen(
          sceneId: state.pathParameters['id']!,
          initialScene: state.extra as Scene?,
        ),
      ),
      GoRoute(
        path: '/player/:id',
        builder: (_, state) {
          final extra = state.extra;
          final args = extra is PlayerRouteArgs ? extra : null;
          return PlayerScreen(
            sceneId: state.pathParameters['id']!,
            initialScene: args?.scene ?? (extra is Scene ? extra : null),
            queue: args?.queue,
          );
        },
      ),
      GoRoute(
        path: '/scene-categories',
        builder: (_, _) => const TagListScreen(sceneCategoriesOnly: true),
      ),
      GoRoute(
        path: '/tags',
        builder: (_, _) => const TagListScreen(sceneCategoriesOnly: false),
      ),
      GoRoute(
        path: '/tags/:id',
        builder: (_, state) {
          final arguments = state.extra as TagBrowseArguments?;
          return TagMediaScreen(
            tagId: state.pathParameters['id']!,
            tagName:
                arguments?.tag.name ??
                state.uri.queryParameters['name'] ??
                '标签内容',
            scenesOnly: arguments?.scenesOnly ?? false,
          );
        },
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

final routerConfigProvider = Provider<RouterConfig<RouteMatchList>>((ref) {
  final router = ref.watch(routerProvider);
  return _BackSafeRouterConfig(router);
});

/// 拦截底栏切换后新分支 Navigator 尚未构建时的系统返回。
///
/// 点击底栏后，GoRouter 会先更新路由配置，而新分支的 Navigator 要等下一帧
/// 构建。此时收到系统返回，GoRouter 的 `popRoute` 会因访问尚未挂载的
/// Navigator 抛出空指针异常，最终被 Flutter 当作未处理而直接退出应用。
class _BackSafeRouterConfig implements RouterConfig<RouteMatchList> {
  _BackSafeRouterConfig(GoRouter router)
    : routerDelegate = _BackSafeRouterDelegate(router.routerDelegate),
      _router = router;

  final GoRouter _router;

  @override
  final _BackSafeRouterDelegate routerDelegate;

  @override
  RouteInformationProvider? get routeInformationProvider =>
      _router.routeInformationProvider;

  @override
  RouteInformationParser<RouteMatchList>? get routeInformationParser =>
      _router.routeInformationParser;

  @override
  BackButtonDispatcher? get backButtonDispatcher =>
      _router.backButtonDispatcher;
}

class _BackSafeRouterDelegate implements RouterDelegate<RouteMatchList> {
  _BackSafeRouterDelegate(this._delegate);

  final RouterDelegate<RouteMatchList> _delegate;
  bool _deferredPopScheduled = false;

  @override
  RouteMatchList? get currentConfiguration => _delegate.currentConfiguration;

  @override
  void addListener(VoidCallback listener) => _delegate.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _delegate.removeListener(listener);

  @override
  Future<void> setInitialRoutePath(RouteMatchList configuration) =>
      _delegate.setInitialRoutePath(configuration);

  @override
  Future<void> setRestoredRoutePath(RouteMatchList configuration) =>
      _delegate.setRestoredRoutePath(configuration);

  @override
  Future<void> setNewRoutePath(RouteMatchList configuration) =>
      _delegate.setNewRoutePath(configuration);

  @override
  Widget build(BuildContext context) => _delegate.build(context);

  bool get _hasUnbuiltShellNavigator {
    final configuration = _delegate.currentConfiguration;
    if (configuration == null || configuration.isEmpty) return false;

    bool visit(RouteMatchBase match) {
      if (match is ShellRouteMatch) {
        if (match.navigatorKey.currentState == null) return true;
        return match.matches.any(visit);
      }
      return false;
    }

    return configuration.matches.any(visit);
  }

  @override
  Future<bool> popRoute() {
    if (!_hasUnbuiltShellNavigator) return _delegate.popRoute();
    if (!_deferredPopScheduled) {
      _deferredPopScheduled = true;
      _scheduleDeferredPop(3);
      WidgetsBinding.instance.scheduleFrame();
    }
    // 先消费本次返回，避免未处理返回触发系统退出。
    return SynchronousFuture<bool>(true);
  }

  void _scheduleDeferredPop(int remainingFrames) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final configuration = _delegate.currentConfiguration;
      if (configuration == null || configuration.isEmpty) {
        _deferredPopScheduled = false;
        return;
      }
      if (!_hasUnbuiltShellNavigator) {
        _deferredPopScheduled = false;
        unawaited(_delegate.popRoute());
        return;
      }
      if (remainingFrames > 0) {
        _scheduleDeferredPop(remainingFrames - 1);
        WidgetsBinding.instance.scheduleFrame();
      } else {
        _deferredPopScheduled = false;
      }
    });
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
