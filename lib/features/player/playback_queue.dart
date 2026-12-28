import 'package:flutter/foundation.dart';

import '../../core/errors.dart';
import '../../core/network/stash_api_client.dart';
import '../../shared/models/scene.dart';

class PlaybackQueueSpec {
  PlaybackQueueSpec({
    required this.serverId,
    required List<String> ids,
    required int initialIndex,
    required this.initialScene,
    Map<String, Scene> initialCache = const {},
  }) : ids = List.unmodifiable(ids),
       initialIndex = ids.isEmpty
           ? 0
           : initialIndex.clamp(0, ids.length - 1),
       initialCache = Map.unmodifiable(initialCache);

  final String serverId;
  final List<String> ids;
  final int initialIndex;
  final Scene initialScene;
  final Map<String, Scene> initialCache;
}

/// Route extra for the player. Legacy callers may still pass a bare [Scene].
class PlayerRouteArgs {
  const PlayerRouteArgs({required this.scene, this.queue});

  final Scene scene;
  final PlaybackQueueSpec? queue;
}

/// Loads adjacent scenes for the player queue in small batches.
///
/// The controller is bound to one [serverId] and [StashApiClient] at
/// construction. Callers should dispose it when switching servers or leaving
/// the player; late responses are discarded by a generation token.
class PlaybackQueueController extends ChangeNotifier {
  PlaybackQueueController({
    required this.api,
    required this.spec,
  }) : _index = spec.ids.isEmpty
           ? -1
           : spec.ids.contains(spec.initialScene.id)
           ? spec.ids.indexOf(spec.initialScene.id)
           : spec.initialIndex,
       _current = spec.initialScene {
    for (final entry in spec.initialCache.entries) {
      _putCache(entry.key, entry.value);
    }
    _putCache(spec.initialScene.id, spec.initialScene);
  }

  static const batchSize = 10;
  static const maxCacheSize = 60;
  static const _maxBatchesPerMove = 10;

  final StashApiClient api;
  final PlaybackQueueSpec spec;

  final Map<String, Scene> _cache = <String, Scene>{};
  int _index;
  Scene _current;
  bool _loading = false;
  String? _error;
  int _operation = 0;
  bool _disposed = false;
  bool _nextExhausted = false;
  bool _previousExhausted = false;
  _QueueDirection? _failedDirection;

  String get serverId => spec.serverId;
  List<String> get ids => spec.ids;
  int get currentIndex => _index;
  Scene get currentScene => _current;
  bool get loading => _loading;
  String? get error => _error;
  bool get hasPrevious => _index > 0 && !_previousExhausted;
  bool get hasNext =>
      _index >= 0 && _index < spec.ids.length - 1 && !_nextExhausted;
  int get cacheSize => _cache.length;

  void _putCache(String id, Scene scene) {
    _cache.remove(id);
    _cache[id] = scene;
    while (_cache.length > maxCacheSize) {
      final oldest = _cache.keys.first;
      if (oldest == _current.id) {
        final value = _cache.remove(oldest)!;
        _cache[oldest] = value;
        if (_cache.keys.first == oldest) break;
      } else {
        _cache.remove(oldest);
      }
    }
  }

  Scene? _cached(String id) {
    final scene = _cache.remove(id);
    if (scene != null) _cache[id] = scene;
    return scene;
  }

  Future<Scene?> next() => _move(_QueueDirection.next);

  Future<Scene?> previous() => _move(_QueueDirection.previous);

  Future<void> retry() async {
    if (_disposed || _error == null) return;
    final direction = _failedDirection;
    if (direction == null) return;
    await _move(direction);
  }

  Future<Scene?> _move(_QueueDirection direction) async {
    if (_disposed) return null;
    if (direction == _QueueDirection.next && !hasNext) return null;
    if (direction == _QueueDirection.previous && !hasPrevious) return null;

    final operation = ++_operation;
    _loading = true;
    _error = null;
    _failedDirection = null;
    _notify();
    try {
      final result = await _resolve(direction, operation);
      if (_disposed || operation != _operation) return null;
      _loading = false;
      if (result == null) {
        if (direction == _QueueDirection.next) {
          _nextExhausted = true;
        } else {
          _previousExhausted = true;
        }
        _error = '队列中没有更多可播放的视频';
        _failedDirection = null;
        _notify();
        return null;
      }
      _index = result.$1;
      _current = result.$2;
      _putCache(_current.id, _current);
      _error = null;
      _failedDirection = null;
      _notify();
      return _current;
    } catch (error) {
      if (_disposed || operation != _operation) return null;
      _loading = false;
      _error = friendlyError(error);
      _failedDirection = direction;
      _notify();
      return null;
    }
  }

  Future<(int, Scene)?> _resolve(
    _QueueDirection direction,
    int operation,
  ) async {
    final ids = spec.ids;
    var target = direction == _QueueDirection.next ? _index + 1 : _index - 1;
    var batches = 0;
    while (target >= 0 && target < ids.length) {
      final cached = _cached(ids[target]);
      if (cached != null) return (target, cached);

      if (batches >= _maxBatchesPerMove) return null;
      final int start;
      final int end;
      if (direction == _QueueDirection.next) {
        start = target;
        end = (target + batchSize).clamp(0, ids.length);
      } else {
        start = (target - batchSize + 1).clamp(0, ids.length);
        end = target + 1;
      }
      final batchIds = ids.sublist(start, end);
      final returned = await api.scenesByIds(batchIds);
      if (_disposed || operation != _operation) return null;
      batches++;
      final byId = <String, Scene>{for (final scene in returned) scene.id: scene};
      for (final scene in returned) {
        _putCache(scene.id, scene);
      }
      if (direction == _QueueDirection.next) {
        for (var i = start; i < end; i++) {
          final scene = byId[ids[i]];
          if (scene != null) return (i, scene);
        }
        target = end;
      } else {
        for (var i = end - 1; i >= start; i--) {
          final scene = byId[ids[i]];
          if (scene != null) return (i, scene);
        }
        target = start - 1;
      }
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _operation++;
    _loading = false;
    super.dispose();
  }
}

enum _QueueDirection { next, previous }
