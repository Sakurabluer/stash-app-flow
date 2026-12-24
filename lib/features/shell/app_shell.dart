import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _exitPromptDuration = Duration(seconds: 2);

  Timer? _exitTimer;
  bool _confirmingExit = false;
  GoRouter? _router;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.of(context);
    if (!identical(router, _router)) {
      _router?.routerDelegate.removeListener(_handleRouteChanged);
      _router = router;
      router.routerDelegate.addListener(_handleRouteChanged);
    }
  }

  @override
  void dispose() {
    _exitTimer?.cancel();
    _exitTimer = null;
    _confirmingExit = false;
    _router?.routerDelegate.removeListener(_handleRouteChanged);
    _router = null;
    super.dispose();
  }

  void _handleRouteChanged() {
    if (!mounted) return;
    final router = _router;
    if (router == null) return;
    final configuration = router.routerDelegate.currentConfiguration;
    if (configuration.isEmpty) return;
    // imperative push（搜索、详情、播放器等）不会修改
    // currentConfiguration.uri，但 routerDelegate.state 会指向被 push 的顶层
    // 路由。底部 shell 处于其他分支时也不在首页。
    final onHome =
        widget.navigationShell.currentIndex == 0 &&
        router.routerDelegate.state.uri.path == '/home';
    if (!onHome) {
      _resetExitConfirmation();
    }
  }

  void _resetExitConfirmation() {
    final hadExitState = _confirmingExit || _exitTimer != null;
    _exitTimer?.cancel();
    _exitTimer = null;
    if (!hadExitState) return;
    _confirmingExit = false;
    if (mounted) {
      setState(() {});
    }
  }

  void _handleSystemBack() {
    final navigationShell = widget.navigationShell;
    if (navigationShell.currentIndex != 0) {
      _resetExitConfirmation();
      navigationShell.goBranch(0);
      return;
    }

    if (_confirmingExit) {
      _resetExitConfirmation();
      unawaited(SystemNavigator.pop());
      return;
    }

    _exitTimer?.cancel();
    _exitTimer = Timer(_exitPromptDuration, () {
      _exitTimer = null;
      if (!mounted) return;
      setState(() => _confirmingExit = false);
    });
    setState(() => _confirmingExit = true);
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleSystemBack();
      },
      child: Scaffold(
        body: Stack(
          children: [
            // 底栏分支是嵌套 Navigator，它发出的“当前无法返回”通知会冒泡到
            // WidgetsApp，覆盖外层 PopScope 的“由框架处理返回”状态，使 Android
            // 取消注册返回回调并直接退出。这里的 PopScope 始终拦截返回，因此
            // 吞掉分支通知，保持框架接管系统返回手势。
            NotificationListener<NavigationNotification>(
              onNotification: (_) => true,
              child: navigationShell,
            ),
            if (_confirmingExit)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: IgnorePointer(
                          child: Material(
                            color: Theme.of(context).colorScheme.inverseSurface,
                            elevation: 6,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                              child: Text(
                                '再按一次返回退出',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onInverseSurface,
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: navigationShell.currentIndex,
          onDestinationSelected: (index) {
            _resetExitConfirmation();
            navigationShell.goBranch(
              index,
              initialLocation: index == navigationShell.currentIndex,
            );
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: '首页',
            ),
            NavigationDestination(
              icon: Icon(Icons.video_library_outlined),
              selectedIcon: Icon(Icons.video_library_rounded),
              label: '媒体库',
            ),
            NavigationDestination(
              icon: Icon(Icons.favorite_border_rounded),
              selectedIcon: Icon(Icons.favorite_rounded),
              label: '收藏',
            ),
            NavigationDestination(
              icon: Icon(Icons.folder_outlined),
              selectedIcon: Icon(Icons.folder_rounded),
              label: '全部',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }
}
