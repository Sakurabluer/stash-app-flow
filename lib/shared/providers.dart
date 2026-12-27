import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/network/stash_api_client.dart';
import '../core/errors.dart';
import '../core/server/server_session.dart';
import 'models/scene.dart';
import 'models/tag_media.dart';

final stashApiProvider = Provider<StashApiClient?>((ref) {
  final session = ref.watch(activeServerSessionProvider);
  if (session == null) return null;
  return StashApiClient(baseUrl: session.baseUrl, apiKey: session.apiKey);
});

final recentScenesProvider = FutureProvider<ScenePage>((ref) async {
  final api = ref.watch(stashApiProvider);
  if (api == null) return const ScenePage(items: [], total: 0);
  return api.findScenes(perPage: 16);
});

final continueWatchingProvider = FutureProvider<List<Scene>>((ref) async {
  final api = ref.watch(stashApiProvider);
  if (api == null) return const [];
  var cancelled = false;
  ref.onDispose(() => cancelled = true);
  const pageSize = 20;
  const maxPages = 3;
  const maxItems = 10;
  final result = <Scene>[];
  final seen = <String>{};
  var fetched = 0;
  for (var page = 1; page <= maxPages; page++) {
    if (cancelled) return const [];
    final response = await api.findScenes(
      page: page,
      perPage: pageSize,
      sort: 'last_played_at',
      direction: 'DESC',
      sceneFilter: {
        'resume_time': {'value': 0, 'modifier': 'GREATER_THAN'},
      },
    );
    if (cancelled) return const [];
    fetched += response.items.length;
    for (final scene in response.items) {
      final progress = scene.progress;
      if (progress <= 0 || progress >= 1) continue;
      if (seen.add(scene.id)) result.add(scene);
      if (result.length >= maxItems) return result;
    }
    if (response.items.isEmpty ||
        fetched >= response.total ||
        response.items.length < pageSize) {
      break;
    }
  }
  return result;
});

final recommendedScenesProvider = FutureProvider<ScenePage>((ref) async {
  final api = ref.watch(stashApiProvider);
  if (api == null) return const ScenePage(items: [], total: 0);
  return api.findScenes(perPage: 10, sort: 'random');
});

final featuredSceneProvider = FutureProvider<Scene?>((ref) async {
  final api = ref.watch(stashApiProvider);
  if (api == null) return null;
  final page = await api.findScenes(perPage: 1, sort: 'random');
  return page.items.firstOrNull;
});

final sceneProvider = FutureProvider.family<Scene?, String>((ref, id) async {
  return ref.watch(stashApiProvider)?.findScene(id);
});

class SearchState {
  const SearchState({
    required this.items,
    required this.total,
    required this.page,
    this.loadingMore = false,
    this.error,
  });

  final List<Scene> items;
  final int total;
  final int page;
  final bool loadingMore;
  final String? error;

  bool get hasMore => items.length < total;
}

final searchControllerProvider = AsyncNotifierProvider.autoDispose
    .family<SearchController, SearchState?, String>(SearchController.new);

class SearchController
    extends AutoDisposeFamilyAsyncNotifier<SearchState?, String> {
  static const _pageSize = 30;
  int _generation = 0;

  @override
  Future<SearchState?> build(String arg) async {
    final generation = ++_generation;
    ref.onDispose(() => _generation++);
    final query = arg.trim();
    final api = ref.watch(stashApiProvider);
    if (api == null || query.isEmpty) return null;
    final result = await api.findScenes(
      page: 1,
      perPage: _pageSize,
      query: query,
    );
    if (generation != _generation) return null;
    return SearchState(items: result.items, total: result.total, page: 1);
  }

  Future<void> retryLoadMore() async {
    final current = state.asData?.value;
    if (current == null || current.error == null) return;
    state = AsyncData(
      SearchState(
        items: current.items,
        total: current.total,
        page: current.page,
      ),
    );
    await loadMore();
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null ||
        current.loadingMore ||
        !current.hasMore ||
        current.error != null) {
      return;
    }
    final api = ref.read(stashApiProvider);
    final query = arg.trim();
    if (api == null || query.isEmpty) return;
    final generation = _generation;
    final nextPage = current.page + 1;
    state = AsyncData(
      SearchState(
        items: current.items,
        total: current.total,
        page: current.page,
        loadingMore: true,
      ),
    );
    try {
      final result = await api.findScenes(
        page: nextPage,
        perPage: _pageSize,
        query: query,
      );
      if (generation != _generation) return;
      final seen = current.items.map((s) => s.id).toSet();
      state = AsyncData(
        SearchState(
          items: [
            ...current.items,
            ...result.items.where((s) => seen.add(s.id)),
          ],
          total: result.total,
          page: nextPage,
        ),
      );
    } catch (error) {
      if (generation != _generation) return;
      state = AsyncData(
        SearchState(
          items: current.items,
          total: current.total,
          page: current.page,
          error: error.toString(),
        ),
      );
    }
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    try {
      await future;
    } catch (_) {
      // The error is already exposed through the provider state.
    }
  }
}

final tagsProvider = FutureProvider<List<MediaTag>>((ref) async {
  final api = ref.watch(stashApiProvider);
  if (api == null) return const [];
  return api.findTags();
});

enum LibraryFilter { all, unwatched, ultraHd, long }

Map<String, dynamic>? librarySceneFilter(LibraryFilter filter) {
  switch (filter) {
    case LibraryFilter.all:
      return null;
    case LibraryFilter.unwatched:
      return {
        'play_count': {'value': 0, 'modifier': 'EQUALS'},
      };
    case LibraryFilter.ultraHd:
      return {
        'resolution': {'value': 'QUAD_HD', 'modifier': 'GREATER_THAN'},
      };
    case LibraryFilter.long:
      return {
        'duration': {'value': 3599, 'modifier': 'GREATER_THAN'},
      };
  }
}

class LibraryState {
  const LibraryState({
    required this.items,
    required this.total,
    required this.page,
    required this.isLoadingMore,
    required this.sort,
    required this.direction,
    this.filter = LibraryFilter.all,
    this.loadMoreError,
  });

  final List<Scene> items;
  final int total;
  final int page;
  final bool isLoadingMore;
  final String sort;
  final String direction;
  final LibraryFilter filter;
  final String? loadMoreError;

  bool get hasMore => items.length < total;

  LibraryState copyWith({
    List<Scene>? items,
    int? total,
    int? page,
    bool? isLoadingMore,
    String? sort,
    String? direction,
    LibraryFilter? filter,
    String? loadMoreError,
    bool clearLoadMoreError = false,
  }) => LibraryState(
    items: items ?? this.items,
    total: total ?? this.total,
    page: page ?? this.page,
    isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    sort: sort ?? this.sort,
    direction: direction ?? this.direction,
    filter: filter ?? this.filter,
    loadMoreError: clearLoadMoreError
        ? null
        : loadMoreError ?? this.loadMoreError,
  );
}

final libraryProvider = AsyncNotifierProvider<LibraryController, LibraryState>(
  LibraryController.new,
);

class LibraryController extends AsyncNotifier<LibraryState> {
  static const _pageSize = 30;
  static const _defaultSort = 'created_at';
  static const _defaultDirection = 'DESC';

  int _generation = 0;
  String? _serverId;
  bool _busy = false;
  AsyncValue<LibraryState>? _activeState;
  String _sort = _defaultSort;
  String _direction = _defaultDirection;
  LibraryFilter _filter = LibraryFilter.all;

  /// 当前选中的排序、方向与筛选；加载或失败期间页面仍可据此显示选中态。
  String get currentSort => _sort;
  String get currentDirection => _direction;
  LibraryFilter get currentFilter => _filter;

  @override
  Future<LibraryState> build() async {
    final api = ref.watch(stashApiProvider);
    _serverId = ref.watch(activeServerSessionProvider)?.id;
    final generation = ++_generation;
    _busy = false;
    _sort = _defaultSort;
    _direction = _defaultDirection;
    _filter = LibraryFilter.all;
    ref.onDispose(() => _generation++);
    if (api == null) {
      return const LibraryState(
        items: [],
        total: 0,
        page: 1,
        isLoadingMore: false,
        sort: _defaultSort,
        direction: _defaultDirection,
        filter: LibraryFilter.all,
      );
    }
    try {
      final page = await api.findScenes(
        perPage: _pageSize,
        sort: _defaultSort,
        direction: _defaultDirection,
      );
      if (generation != _generation) {
        final desired = _activeState;
        if (desired != null) {
          Future<void>.microtask(() {
            if (generation != _generation && _activeState == desired) {
              state = desired;
            }
          });
          if (desired.hasValue) return desired.requireValue;
          if (desired.hasError) {
            Error.throwWithStackTrace(
              desired.error!,
              desired.stackTrace ?? StackTrace.current,
            );
          }
        }
        return state.asData?.value ??
            const LibraryState(
              items: [],
              total: 0,
              page: 1,
              isLoadingMore: false,
              sort: _defaultSort,
              direction: _defaultDirection,
              filter: LibraryFilter.all,
            );
      }
      final initial = LibraryState(
        items: page.items,
        total: page.total,
        page: 1,
        isLoadingMore: false,
        sort: _defaultSort,
        direction: _defaultDirection,
        filter: LibraryFilter.all,
      );
      _activeState = AsyncData(initial);
      return initial;
    } catch (error, stackTrace) {
      if (generation != _generation) {
        final current = state.asData?.value;
        if (current != null) return current;
        return const LibraryState(
          items: [],
          total: 0,
          page: 1,
          isLoadingMore: false,
          sort: _defaultSort,
          direction: _defaultDirection,
          filter: LibraryFilter.all,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> changeSort(
    String sort,
    String direction, {
    LibraryFilter? filter,
  }) => _reload(sort, direction, filter ?? _filter);

  Future<void> changeFilter(LibraryFilter filter) {
    if (filter == _filter && state.asData?.value != null) {
      return Future<void>.value();
    }
    return _reload(_sort, _direction, filter);
  }

  Future<void> _reload(
    String sort,
    String direction,
    LibraryFilter filter,
  ) async {
    final api = ref.read(stashApiProvider);
    if (api == null) return;
    _sort = sort;
    _direction = direction;
    _filter = filter;
    final generation = ++_generation;
    final serverId = _serverId;
    _busy = true;
    _activeState = const AsyncLoading();
    state = const AsyncLoading();
    try {
      final page = await api.findScenes(
        perPage: _pageSize,
        sort: sort,
        direction: direction,
        sceneFilter: librarySceneFilter(filter),
      );
      if (generation != _generation || serverId != _serverId) return;
      final next = AsyncData(
        LibraryState(
          items: page.items,
          total: page.total,
          page: 1,
          isLoadingMore: false,
          sort: sort,
          direction: direction,
          filter: filter,
        ),
      );
      _activeState = next;
      state = next;
    } catch (error, stackTrace) {
      if (generation != _generation || serverId != _serverId) return;
      final next = AsyncError<LibraryState>(error, stackTrace);
      _activeState = next;
      state = next;
    } finally {
      if (generation == _generation) _busy = false;
    }
  }

  Future<void> refresh() async {
    final current = state.asData?.value;
    await _reload(
      current?.sort ?? _sort,
      current?.direction ?? _direction,
      current?.filter ?? _filter,
    );
  }

  Future<void> retryLoadMore() async {
    final current = state.asData?.value;
    if (current == null || current.loadMoreError == null) return;
    state = AsyncData(current.copyWith(clearLoadMoreError: true));
    await loadMore();
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    final api = ref.read(stashApiProvider);
    if (current == null ||
        api == null ||
        !current.hasMore ||
        current.isLoadingMore ||
        _busy) {
      return;
    }
    final generation = _generation;
    final serverId = _serverId;
    final nextPage = current.page + 1;
    final sort = current.sort;
    final direction = current.direction;
    final filter = current.filter;
    state = AsyncData(
      current.copyWith(isLoadingMore: true, clearLoadMoreError: true),
    );
    try {
      final result = await api.findScenes(
        page: nextPage,
        perPage: _pageSize,
        sort: sort,
        direction: direction,
        sceneFilter: librarySceneFilter(filter),
      );
      if (generation != _generation || serverId != _serverId) return;
      final latest = state.asData?.value;
      if (latest == null) return;
      final seen = latest.items.map((scene) => scene.id).toSet();
      state = AsyncData(
        latest.copyWith(
          items: [
            ...latest.items,
            ...result.items.where((scene) => seen.add(scene.id)),
          ],
          total: result.total,
          page: nextPage,
          isLoadingMore: false,
          clearLoadMoreError: true,
        ),
      );
    } catch (error) {
      if (generation != _generation || serverId != _serverId) return;
      final latest = state.asData?.value ?? current;
      state = AsyncData(
        latest.copyWith(isLoadingMore: false, loadMoreError: friendlyError(error)),
      );
    }
  }
}

final favoritesProvider =
    AsyncNotifierProvider<FavoritesController, Set<String>>(
      FavoritesController.new,
    );

final favoritesErrorProvider = StateProvider<String?>((ref) => null);

class FavoritesController extends AsyncNotifier<Set<String>> {
  final Map<String, Set<String>> _savedByServer = <String, Set<String>>{};
  final Map<String, Future<void>> _queues = <String, Future<void>>{};
  final Map<String, Completer<void>> _readyByServer =
      <String, Completer<void>>{};
  final Map<String, bool> _loadFailedByServer = <String, bool>{};
  final Map<String, String> _lastErrorByServer = <String, String>{};
  bool _saveFailed = false;
  String? _lastError;
  String? _activeServerId;

  bool get saveFailed => _saveFailed;
  String? get lastError => _lastError;

  @override
  Future<Set<String>> build() async {
    final serverId = ref.watch(activeServerSessionProvider)?.id;
    _activeServerId = serverId;
    _saveFailed = false;
    _lastError = null;
    if (serverId == null) {
      return <String>{};
    }
    final ready = Completer<void>();
    _readyByServer[serverId] = ready;
    _loadFailedByServer.remove(serverId);
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = Set<String>.unmodifiable(
        preferences.getStringList(_key(serverId))?.toSet() ?? const <String>{},
      );
      _savedByServer[serverId] = stored;
      if (!ready.isCompleted) ready.complete();
      if (serverId != _activeServerId) return stored;
      return stored;
    } catch (error) {
      _loadFailedByServer[serverId] = true;
      _lastErrorByServer[serverId] = error.toString();
      if (!ready.isCompleted) ready.complete();
      rethrow;
    }
  }

  Future<void> toggle(String id) async {
    final serverId = ref.read(activeServerSessionProvider)?.id;
    if (serverId == null) return;
    void report(String error) {
      _lastErrorByServer[serverId] = error;
      if (serverId == _activeServerId) {
        _lastError = error;
        _saveFailed = true;
        try {
          ref.read(favoritesErrorProvider.notifier).state = error;
        } catch (_) {}
      }
    }

    final previous = _queues[serverId] ?? Future<void>.value();
    final completer = Completer<void>();
    final queueEntry = completer.future;
    _queues[serverId] = queueEntry;
    try {
      await previous;
      final ready = _readyByServer[serverId];
      if (ready != null && !ready.isCompleted) await ready.future;
      // Apply to the originating server's key even if the UI has since
      // switched servers; state is only published when it is still active.
      await _toggleQueued(serverId, id, report);
    } catch (error) {
      report('收藏保存失败：$error');
    } finally {
      completer.complete();
      if (identical(_queues[serverId], queueEntry)) {
        _queues.remove(serverId);
      }
    }
  }

  Future<void> _toggleQueued(
    String serverId,
    String id,
    void Function(String error) reportError,
  ) async {
    if (_loadFailedByServer[serverId] == true) {
      reportError(_lastErrorByServer[serverId] ?? '收藏读取失败');
      return;
    }
    final saved = _savedByServer[serverId];
    if (saved == null) {
      reportError('收藏仍在加载中，请稍后再试');
      return;
    }
    final next = {...saved};
    if (next.contains(id)) {
      next.remove(id);
    } else {
      next.add(id);
    }
    final immutable = Set<String>.unmodifiable(next);
    final previousSaved = saved;
    if (serverId == _activeServerId) state = AsyncData(immutable);
    try {
      final preferences = await SharedPreferences.getInstance();
      final ok = await preferences.setStringList(
        _key(serverId),
        immutable.toList(growable: false),
      );
      if (!ok) {
        await _restoreSnapshot(preferences, serverId, previousSaved);
        if (serverId == _activeServerId) state = AsyncData(previousSaved);
        reportError('收藏保存失败，请重试');
        return;
      }
      _savedByServer[serverId] = immutable;
      _lastErrorByServer.remove(serverId);
      if (serverId == _activeServerId) {
        _saveFailed = false;
        _lastError = null;
      }
    } catch (error) {
      try {
        final preferences = await SharedPreferences.getInstance();
        await _restoreSnapshot(preferences, serverId, previousSaved);
      } catch (_) {}
      if (serverId == _activeServerId) state = AsyncData(previousSaved);
      reportError(error.toString());
    }
  }

  Future<void> _restoreSnapshot(
    SharedPreferences preferences,
    String serverId,
    Set<String> snapshot,
  ) async {
    if (snapshot.isEmpty) {
      await preferences.remove(_key(serverId));
    } else {
      await preferences.setStringList(
        _key(serverId),
        snapshot.toList(growable: false),
      );
    }
  }

  static String _key(String serverId) => 'favorite_scene_ids_$serverId';
}

class FavoriteScenesState {
  const FavoriteScenesState({
    this.items = const <Scene>[],
    this.pendingIds = const <String>[],
    this.totalIds = 0,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final List<Scene> items;
  // 尚未成功请求详情的收藏 ID，保持收藏集合中的原始顺序。
  final List<String> pendingIds;
  // 当前收藏集合的 ID 总数，包含已加载、待加载与已删除项。
  final int totalIds;
  final bool loadingMore;
  final String? loadMoreError;

  bool get hasMore => pendingIds.isNotEmpty;

  FavoriteScenesState copyWith({
    List<Scene>? items,
    List<String>? pendingIds,
    int? totalIds,
    bool? loadingMore,
    String? loadMoreError,
    bool clearLoadMoreError = false,
  }) => FavoriteScenesState(
    items: items ?? this.items,
    pendingIds: pendingIds ?? this.pendingIds,
    totalIds: totalIds ?? this.totalIds,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreError: clearLoadMoreError
        ? null
        : loadMoreError ?? this.loadMoreError,
  );
}

final favoriteScenesProvider =
    AsyncNotifierProvider<FavoriteScenesController, FavoriteScenesState>(
      FavoriteScenesController.new,
    );

class FavoriteScenesController extends AsyncNotifier<FavoriteScenesState> {
  static const _batchSize = 30;
  static const _empty = FavoriteScenesState();

  int _generation = 0;
  String? _serverId;
  Set<String>? _lastFavoriteIds;
  final Map<String, Scene> _loadedById = <String, Scene>{};
  final Set<String> _missingIds = <String>{};

  bool _sameIds(Set<String> a, Set<String> b) =>
      a.length == b.length && a.every(b.contains);

  @override
  Future<FavoriteScenesState> build() async {
    final api = ref.watch(stashApiProvider);
    final serverId = ref.watch(activeServerSessionProvider)?.id;
    final generation = ++_generation;
    ref.onDispose(() => _generation++);

    if (serverId != _serverId) {
      _serverId = serverId;
      _lastFavoriteIds = null;
      _loadedById.clear();
      _missingIds.clear();
    }

    final ids = await ref.watch(favoritesProvider.future);
    if (generation != _generation) return _empty;

    final favoriteIds = ids.toList(growable: false);
    final previousIds = _lastFavoriteIds;
    final changed = previousIds == null || !_sameIds(previousIds, ids);
    if (changed) {
      // 取消收藏的场景立即从列表消失；重新收藏时再请求详情。
      _loadedById.removeWhere((id, _) => !ids.contains(id));
      _missingIds.removeWhere((id) => !ids.contains(id));
    }

    if (api == null || favoriteIds.isEmpty) {
      _loadedById.clear();
      _missingIds.clear();
      _lastFavoriteIds = ids;
      return _empty;
    }

    if (!changed && (_loadedById.isNotEmpty || _missingIds.isNotEmpty)) {
      // 收藏集合未变时的重建（如扫描后刷新）：重新拉取已加载详情与之前
      // 缺失的 ID（可能已在服务器恢复），保持已加载窗口与待加载顺序。
      final previouslyMissing = _missingIds.toList(growable: false);
      final loadedIds = favoriteIds
          .where(_loadedById.containsKey)
          .toList(growable: false);
      final reloadIds = [...loadedIds, ...previouslyMissing];
      _missingIds.clear();
      for (var i = 0; i < reloadIds.length; i += _batchSize) {
        final end = i + _batchSize < reloadIds.length
            ? i + _batchSize
            : reloadIds.length;
        final batch = reloadIds.sublist(i, end);
        try {
          final scenes = await api.scenesByIds(batch);
          if (generation != _generation) return _empty;
          _indexBatch(batch, scenes);
        } catch (error) {
          if (generation != _generation) return _empty;
          // 保留已加载批次，把缺失 ID 恢复为缺失，避免变成待加载项。
          _missingIds.addAll(previouslyMissing);
          return _stateFor(favoriteIds, loadMoreError: '部分收藏详情加载失败：$error');
        }
      }
      _lastFavoriteIds = ids;
      return _stateFor(favoriteIds);
    }

    final Iterable<String> candidates;
    if (changed && previousIds != null) {
      // 收藏变化时只为新增收藏请求详情，原有待加载批次留给 loadMore。
      candidates = favoriteIds.where(
        (id) =>
            !previousIds.contains(id) &&
            !_loadedById.containsKey(id) &&
            !_missingIds.contains(id),
      );
    } else {
      candidates = favoriteIds.where(
        (id) => !_loadedById.containsKey(id) && !_missingIds.contains(id),
      );
    }
    final batch = candidates.take(_batchSize).toList(growable: false);
    if (batch.isEmpty) {
      _lastFavoriteIds = ids;
      return _stateFor(favoriteIds);
    }
    final incremental = changed && previousIds != null;
    try {
      final scenes = await api.scenesByIds(batch);
      if (generation != _generation) return _empty;
      _indexBatch(batch, scenes);
      _lastFavoriteIds = ids;
      return _stateFor(favoriteIds);
    } catch (error) {
      if (generation != _generation) return _empty;
      if (!incremental) rethrow;
      // 收藏变化时新增批次的请求失败：保留已加载内容，新 ID 留在 pending。
      return _stateFor(favoriteIds, loadMoreError: '部分收藏详情加载失败：$error');
    }
  }

  // 记录一批请求结果；服务端过滤掉的已删除场景不会再次进入 pending。
  Map<String, Scene> _indexBatch(List<String> ids, List<Scene> scenes) {
    final byId = {for (final scene in scenes) scene.id: scene};
    for (final id in ids) {
      final scene = byId[id];
      if (scene != null) {
        _loadedById[id] = scene;
        _missingIds.remove(id);
      } else {
        _loadedById.remove(id);
        _missingIds.add(id);
      }
    }
    return byId;
  }

  FavoriteScenesState _stateFor(
    List<String> favoriteIds, {
    String? loadMoreError,
  }) {
    final items = <Scene>[];
    final pending = <String>[];
    for (final id in favoriteIds) {
      final scene = _loadedById[id];
      if (scene != null) {
        items.add(scene);
      } else if (!_missingIds.contains(id)) {
        pending.add(id);
      }
    }
    return FavoriteScenesState(
      items: items,
      pendingIds: pending,
      totalIds: favoriteIds.length,
      loadMoreError: loadMoreError,
    );
  }

  Future<void> retryLoadMore() async {
    final asyncState = state;
    final current = asyncState.asData?.value;
    if (asyncState.isLoading ||
        current == null ||
        current.loadMoreError == null) {
      return;
    }
    state = AsyncData(current.copyWith(clearLoadMoreError: true));
    await loadMore();
  }

  Future<void> loadMore() async {
    final asyncState = state;
    final current = asyncState.asData?.value;
    final api = ref.read(stashApiProvider);
    if (asyncState.isLoading ||
        current == null ||
        api == null ||
        current.loadingMore ||
        !current.hasMore ||
        current.loadMoreError != null) {
      return;
    }
    final generation = _generation;
    final serverId = _serverId;
    final batch = current.pendingIds.take(_batchSize).toList(growable: false);
    if (batch.isEmpty) return;
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final scenes = await api.scenesByIds(batch);
      if (generation != _generation || serverId != _serverId) return;
      final latest = state.asData?.value;
      if (latest == null) return;
      final byId = _indexBatch(batch, scenes);
      final batchIds = batch.toSet();
      final remaining = latest.pendingIds
          .where((id) => !batchIds.contains(id))
          .toList(growable: false);
      final seen = latest.items.map((scene) => scene.id).toSet();
      final appended = <Scene>[];
      for (final id in batch) {
        final scene = byId[id];
        if (scene != null && seen.add(scene.id)) appended.add(scene);
      }
      state = AsyncData(
        FavoriteScenesState(
          items: [...latest.items, ...appended],
          pendingIds: remaining,
          totalIds: latest.totalIds,
        ),
      );
    } catch (error) {
      if (generation != _generation || serverId != _serverId) return;
      final latest = state.asData?.value ?? current;
      state = AsyncData(
        latest.copyWith(loadingMore: false, loadMoreError: '部分收藏详情加载失败：$error'),
      );
    }
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    try {
      await future;
    } catch (_) {
      // The error is already exposed through the provider state.
    }
  }
}
