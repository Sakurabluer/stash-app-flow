import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/stash_api_client.dart';
import '../../core/server/server_session.dart';
import '../../shared/providers.dart';
import 'directory_index.dart';

DirectoryIndex _decodeIndex(String json) =>
    DirectoryIndex.fromJson(jsonDecode(json) as Map<String, dynamic>);
DirectoryIndex _buildIndex(Map<String, dynamic> json) =>
    DirectoryIndex.fromJson(json);

class DirectoryState {
  const DirectoryState({
    this.index,
    this.loading = true,
    this.error,
    this.loaded = 0,
    this.total = 0,
    this.pinned = const {},
    this.hidden = const {},
    this.complete = true,
  });
  final DirectoryIndex? index;
  final bool loading;
  final String? error;
  final int loaded;
  final int total;
  final Set<String> pinned;
  final Set<String> hidden;

  /// Whether [index] contains both folders and videos. When false, [index]
  /// only describes the directory tree and must not be cached.
  final bool complete;

  bool isHidden(String path) => hidden.any((root) => pathWithin(path, root));

  DirectoryState copyWith({
    DirectoryIndex? index,
    bool? loading,
    String? error,
    int? loaded,
    int? total,
    Set<String>? pinned,
    Set<String>? hidden,
    bool? complete,
  }) => DirectoryState(
    index: index ?? this.index,
    loading: loading ?? this.loading,
    error: error,
    loaded: loaded ?? this.loaded,
    total: total ?? this.total,
    pinned: pinned ?? this.pinned,
    hidden: hidden ?? this.hidden,
    complete: complete ?? this.complete,
  );
}

final directoryProvider = NotifierProvider<DirectoryController, DirectoryState>(
  DirectoryController.new,
);

/// Warms up the directory snapshot in the background after the home screen's
/// first request, keeping [directoryProvider] alive across page changes.
/// One connection triggers one automatic restore/fetch through
/// [DirectoryController.build]; switching servers rebuilds this provider.
final directoryWarmupProvider = Provider<void>((ref) {
  final session = ref.watch(activeServerSessionProvider);
  if (session == null) return;
  var disposed = false;
  ref.onDispose(() => disposed = true);
  unawaited(() async {
    try {
      await ref.read(recentScenesProvider.future);
    } catch (_) {
      // A failed home request must not block directory warmup.
    }
    if (disposed) return;
    ref.listen(directoryProvider, (_, _) {});
  }());
});

class DirectoryController extends Notifier<DirectoryState> {
  int _generation = 0;
  StashApiClient? _api;
  String? _serverId;
  bool _restored = false;
  Future<void>? _inFlight;
  Future<void>? _afterScanInFlight;
  Future<void>? _restoreFuture;

  @override
  DirectoryState build() {
    _api = ref.watch(stashApiProvider);
    _serverId = ref.watch(activeServerSessionProvider)?.id;
    final generation = ++_generation;
    _restored = false;
    _inFlight = null;
    _afterScanInFlight = null;
    _restoreFuture = null;
    ref.onDispose(() => _generation++);
    final id = _serverId;
    if (id != null && _api != null) {
      _restoreFuture = Future.microtask(() => _restore(id, generation));
    }
    return DirectoryState(loading: id != null, complete: false);
  }

  Future<void> _restore(String id, int generation) async {
    try {
      SharedPreferences? preferences;
      DirectoryIndex? index;
      try {
        preferences = await SharedPreferences.getInstance();
        final raw =
            preferences.getString('directory_index_v2_$id') ??
            preferences.getString('directory_index_v1_$id');
        if (raw != null) index = await compute(_decodeIndex, raw);
      } catch (_) {
        // A corrupt/old cache is replaced with a fresh complete snapshot.
      }
      if (generation != _generation) return;
      state = DirectoryState(
        index: index,
        loading: true,
        complete: index != null,
        pinned:
            preferences?.getStringList('directory_pinned_$id')?.toSet() ?? {},
        hidden:
            preferences?.getStringList('directory_hidden_$id')?.toSet() ?? {},
      );
      await _runFetch();
    } finally {
      if (generation == _generation) {
        _restored = true;
      }
    }
  }

  Future<void> refresh() async {
    if (_api == null) return;
    final restoring = _restoreFuture;
    if (!_restored && restoring != null) {
      await restoring;
      return;
    }
    final pending = _inFlight;
    if (pending != null) return pending;
    await _runFetch();
  }

  /// Refreshes lists/directories after a scan and waits for the actual result.
  /// If a fetch was already in flight before the scan completed, one additional
  /// round is started and awaited; failures keep the previous snapshot.
  Future<void> refreshAfterScan() {
    if (_api == null) return Future<void>.value();
    final existing = _afterScanInFlight;
    if (existing != null) return existing;
    final generation = _generation;
    late final Future<void> future;
    future = _refreshAfterScan(generation).whenComplete(() {
      if (identical(_afterScanInFlight, future)) _afterScanInFlight = null;
    });
    _afterScanInFlight = future;
    return future;
  }

  Future<void> _refreshAfterScan(int generation) async {
    final restoring = _restoreFuture;
    if (restoring != null) await restoring;
    final pending = _inFlight;
    if (pending != null) await pending;
    if (generation != _generation || _api == null) return;
    await _runFetch();
  }

  Future<void> _runFetch() {
    final generation = _generation;
    final future = _fetch(generation).whenComplete(() {
      if (generation == _generation) {
        _inFlight = null;
      }
    });
    _inFlight = future;
    return future;
  }

  Future<void> _fetch(int generation) async {
    final api = _api;
    final serverId = _serverId;
    if (api == null || serverId == null) return;
    final hadComplete = state.index != null && state.complete;
    state = state.copyWith(loading: true, loaded: 0, total: 0, error: null);
    try {
      final config = await api.scanConfiguration();
      if (generation != _generation) return;
      final folders = <String, ServerFolder>{};
      for (var page = 1; ; page++) {
        final result = await api.folderPage(page);
        if (generation != _generation) return;
        for (final folder in result.folders) {
          folders[folder.id] = folder;
        }
        if (folders.length >= result.total) break;
        if (result.folders.isEmpty) {
          throw const StashApiException('目录数据发生变化，请刷新重试');
        }
      }
      // Without a complete snapshot, publish the directory tree first so the
      // user can browse while videos are still loading.
      if (!hadComplete) {
        final treePayload = {
          'videos': const <Object>[],
          'roots': config.roots,
          'updatedAt': DateTime.now().toIso8601String(),
          'folders': folders.values.map((f) => f.toJson()).toList(),
        };
        final tree = await compute(_buildIndex, treePayload);
        if (generation != _generation) return;
        state = state.copyWith(
          index: tree,
          complete: false,
          loading: true,
          loaded: 0,
          total: 0,
          error: null,
        );
      }
      final videos = <String, DirectoryVideo>{};
      for (var page = 1; ; page++) {
        final result = await api.directoryPage(page);
        if (generation != _generation) return;
        for (final video in result.videos) {
          videos[video.id] = video;
        }
        if (!hadComplete) {
          state = state.copyWith(loaded: videos.length, total: result.total);
        }
        if (videos.length >= result.total) break;
        if (result.videos.isEmpty) {
          throw const StashApiException('视频数据发生变化，请刷新重试');
        }
      }
      if (generation != _generation) return;
      final payload = {
        'videos': videos.values.map((v) => v.toJson()).toList(),
        'roots': config.roots,
        'updatedAt': DateTime.now().toIso8601String(),
        'folders': folders.values.map((f) => f.toJson()).toList(),
      };
      final index = await compute(_buildIndex, payload);
      if (generation != _generation) return;
      state = state.copyWith(
        index: index,
        complete: true,
        loading: false,
        loaded: videos.length,
        total: videos.length,
        error: null,
      );
      try {
        final preferences = await SharedPreferences.getInstance();
        if (generation != _generation) return;
        await preferences.setString(
          'directory_index_v2_$serverId',
          jsonEncode(payload),
        );
      } catch (_) {
        if (generation == _generation) {
          state = state.copyWith(error: '目录已更新，但本地缓存保存失败');
        }
      }
    } catch (error) {
      if (generation == _generation) {
        state = state.copyWith(loading: false, error: error.toString());
      }
    }
  }

  Future<void> togglePinned(String path) => _savePreference(path, true);
  Future<void> toggleHidden(String path) => _savePreference(path, false);

  Future<void> _savePreference(String path, bool pin) async {
    final id = _serverId;
    if (id == null) return;
    final generation = _generation;
    final values = {...(pin ? state.pinned : state.hidden)};
    final key = pathKey(path);
    values.contains(key) ? values.remove(key) : values.add(key);
    state = state.copyWith(
      pinned: pin ? values : null,
      hidden: pin ? null : values,
      error: state.error,
    );
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList(
        'directory_${pin ? 'pinned' : 'hidden'}_$id',
        values.toList(),
      );
    } catch (_) {
      if (generation == _generation) {
        state = state.copyWith(error: '目录偏好保存失败，请重试');
      }
    }
  }
}
