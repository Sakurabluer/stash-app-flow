import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/network/stash_api_client.dart';
import '../../shared/models/scene.dart';
import 'directory_images.dart';
import 'directory_index.dart';
import 'directory_providers.dart';

/// Holds directory browsing state (video window, sorting, loading) without
/// depending on widgets, BuildContext or Riverpod.
class DirectoryBrowserController extends ChangeNotifier {
  DirectoryBrowserController({
    required this.api,
    required this.path,
    required this.recursive,
    required this.sceneId,
    bool initialImages = false,
    this.standalone = false,
  }) : _images = initialImages,
       _byDate = initialImages,
       _descending = initialImages {
    _directoryState = const DirectoryState();
  }

  final StashApiClient? api;
  final String? path;
  final bool recursive;
  final String? sceneId;
  final bool standalone;

  bool _images;
  bool _byDate;
  bool _descending;
  bool _kindInitialized = false;
  bool _sortInitialized = false;
  DirectoryIndex? _index;
  bool _indexComplete = false;
  String _hiddenKey = '';
  List<String> _ids = [];
  List<String> _loadedIds = [];
  List<Scene> _scenes = [];
  bool _loading = false;
  bool _retryPrevious = false;
  String? _error;
  int _start = 0;
  int _end = 0;
  int _request = 0;
  bool _disposed = false;
  DirectoryState _directoryState = const DirectoryState();

  bool get images => _images;
  bool get byDate => _byDate;
  bool get descending => _descending;
  bool get kindInitialized => _kindInitialized;
  bool get sortInitialized => _sortInitialized;
  DirectoryIndex? get index => _index;
  bool get indexComplete => _indexComplete;
  String get hiddenKey => _hiddenKey;
  List<String> get ids => _ids;
  List<String> get loadedIds => _loadedIds;
  List<Scene> get scenes => _scenes;
  bool get loading => _loading;
  bool get retryPrevious => _retryPrevious;
  String? get error => _error;
  int get start => _start;
  int get end => _end;

  DirectoryImageQuery get imageQuery => (
    path: path!,
    recursive: recursive,
    byDate: _byDate,
    descending: _descending,
  );
  DirectoryScope get scope => (path: path!, recursive: recursive);

  String directoryLocationFor(String path, {String? sceneId}) =>
      directoryLocationForPath(
        path,
        sceneId: sceneId,
        standalone: standalone,
      );

  String contentsLocationFor(String path, {bool images = false}) =>
      contentsLocationForPath(
        path,
        images: images,
        standalone: standalone,
      );

  /// Applies a refreshed directory snapshot. Returns true when the snapshot
  /// changed in a way that requires resetting the video window.
  bool sync(DirectoryState state) {
    final index = state.index;
    if (index == null) return false;
    final hiddenKey = jsonEncode(state.hidden.toList()..sort());
    if (identical(index, _index) &&
        hiddenKey == _hiddenKey &&
        state.complete == _indexComplete) {
      return false;
    }
    _directoryState = state;
    final focus = _index == null;
    _index = index;
    _hiddenKey = hiddenKey;
    _indexComplete = state.complete;
    if (!_kindInitialized && path != null && state.complete) {
      _images =
          _images ||
          (!recursive &&
              sceneId == null &&
              index.sceneCount(path!, recursive: true, hidden: state.hidden) ==
                  0);
      if (!_sortInitialized) {
        _byDate = _images;
        _descending = _images;
      }
      _kindInitialized = true;
    }
    _resetVideos(state, focus: focus);
    return true;
  }

  void _resetVideos(DirectoryState state, {bool focus = false}) {
    _request++;
    if (_images) {
      _ids = [];
      _start = 0;
      _end = 0;
      _loadedIds = [];
      _scenes = [];
      _loading = false;
      _error = null;
      return;
    }
    _ids = path == null || state.index == null
        ? []
        : state.index!.sceneIds(
            path!,
            recursive: recursive,
            byDate: _byDate,
            descending: _descending,
            hidden: state.hidden,
          );
    final targetId = sceneId;
    final position = targetId == null ? -1 : _ids.indexOf(targetId);
    if (!focus &&
        _scenes.isNotEmpty &&
        _windowMatches() &&
        (targetId == null || (position >= _start && position < _end))) {
      _end = (_start + _scenes.length).clamp(0, _ids.length);
      _loading = false;
      _error = null;
      return;
    }
    _start = position >= 0 ? position : 0;
    _end = _start;
    _loadedIds = [];
    _scenes = [];
    _loading = false;
    _error = null;
    if (!_images) Future.microtask(loadMoreVideos);
  }

  bool _windowMatches() {
    if (_loadedIds.length != _scenes.map((s) => s.id).length) return false;
    for (var i = 0; i < _loadedIds.length; i++) {
      if (_loadedIds[i] != _scenes[i].id) return false;
    }
    if (_start + _loadedIds.length > _ids.length) return false;
    for (var i = 0; i < _loadedIds.length; i++) {
      if (_ids[_start + i] != _loadedIds[i]) return false;
    }
    return true;
  }

  Future<void> loadMoreVideos({bool previous = false}) async {
    if (_disposed ||
        _loading ||
        (previous ? _start == 0 : _end >= _ids.length)) {
      return;
    }
    final api = this.api;
    if (api == null) return;
    final request = _request;
    final begin = previous ? (_start - 30).clamp(0, _start) : _end;
    final end = previous ? _start : (_end + 30).clamp(0, _ids.length);
    _loading = true;
    _error = null;
    _retryPrevious = previous;
    _notify();
    try {
      final items = await api.scenesByIds(_ids.sublist(begin, end));
      if (_disposed || request != _request) return;
      if (previous) {
        _start = begin;
        _scenes = [...items, ..._scenes];
        _loadedIds = [..._ids.sublist(begin, end), ..._loadedIds];
      } else {
        _end = end;
        _scenes = [..._scenes, ...items];
        _loadedIds = [..._loadedIds, ..._ids.sublist(begin, end)];
      }
      _loading = false;
      _notify();
    } catch (error) {
      if (!_disposed && request == _request) {
        _loading = false;
        _error = error.toString();
        _notify();
      }
    }
  }

  Future<void> retryVideos() => loadMoreVideos(previous: _retryPrevious);

  bool get canLoadVideosOnScroll => !_disposed && _error == null;

  void changeKind(bool images, DirectoryState state) {
    if (_disposed) return;
    _directoryState = state;
    _images = images;
    _kindInitialized = true;
    _sortInitialized = true;
    _byDate = images;
    _descending = images;
    _resetVideos(state);
    _notify();
  }

  void changeSort(String action, DirectoryState state) {
    if (_disposed) return;
    _directoryState = state;
    if (action == 'direction') {
      _descending = !_descending;
    } else {
      _byDate = action == 'date';
      _descending = _byDate;
    }
    _sortInitialized = true;
    _resetVideos(state);
    _notify();
  }

  String? source(Iterable<String> files, DirectoryState state) {
    final matching =
        files.where((p) => fileInScope(p, scope, state.hidden)).toList()
          ..sort(naturalCompare);
    return matching.firstOrNull;
  }

  DirectoryState get directoryState => _directoryState;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _request++;
    super.dispose();
  }
}

String directoryLocation(
  String path, {
  String? sceneId,
  bool standalone = false,
}) => Uri(
  path: standalone ? '/browse/directory' : '/all/directory',
  queryParameters: {'path': path, 'scene': ?sceneId},
).toString();

String directoryContentsLocation(
  String path, {
  bool images = false,
  bool standalone = false,
}) => Uri(
  path: standalone ? '/browse/contents' : '/all/contents',
  queryParameters: {'path': path, 'type': images ? 'images' : 'videos'},
).toString();

String directoryLocationForPath(
  String path, {
  String? sceneId,
  bool standalone = false,
}) => directoryLocation(path, sceneId: sceneId, standalone: standalone);

String contentsLocationForPath(
  String path, {
  bool images = false,
  bool standalone = false,
}) => directoryContentsLocation(
  path,
  images: images,
  standalone: standalone,
);
