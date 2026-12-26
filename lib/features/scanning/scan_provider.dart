import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/stash_api_client.dart';
import '../../core/server/server_session.dart';
import '../../shared/providers.dart';
import '../directories/directory_providers.dart';

class ScanState {
  const ScanState({
    this.job,
    this.busy = false,
    this.error,
    this.path,
    this.uncertain = false,
    this.refreshError,
    this.scopeKnown = true,
    this.checking = false,
    this.refreshing = false,
  });

  final ScanJob? job;
  final bool busy;
  final String? error;
  final String? path;
  final bool uncertain;
  final String? refreshError;
  final bool scopeKnown;
  final bool checking;
  final bool refreshing;

  bool get blocked =>
      busy ||
      checking ||
      refreshing ||
      uncertain ||
      (job?.active ?? false) ||
      (job != null && job!.status == 'UNKNOWN' && uncertain);

  ScanState copyWith({
    ScanJob? job,
    bool? busy,
    String? error,
    bool clearError = false,
    String? path,
    bool clearPath = false,
    bool? uncertain,
    String? refreshError,
    bool clearRefreshError = false,
    bool? scopeKnown,
    bool? checking,
    bool? refreshing,
  }) => ScanState(
    job: job ?? this.job,
    busy: busy ?? this.busy,
    error: clearError ? null : error ?? this.error,
    path: clearPath ? null : path ?? this.path,
    uncertain: uncertain ?? this.uncertain,
    refreshError: clearRefreshError ? null : refreshError ?? this.refreshError,
    scopeKnown: scopeKnown ?? this.scopeKnown,
    checking: checking ?? this.checking,
    refreshing: refreshing ?? this.refreshing,
  );
}

final scanProvider = NotifierProvider<ScanController, ScanState>(
  ScanController.new,
);

class _ScanRecord {
  const _ScanRecord({
    this.jobId,
    this.submissionId,
    this.scope = 'unknown',
    this.path,
    this.generatePreviews = false,
    this.submittedAt,
    this.refreshPending = false,
  });

  final String? jobId;
  final String? submissionId;
  // 'all', 'path' or 'unknown'.
  final String scope;
  final String? path;
  final bool generatePreviews;
  final int? submittedAt;
  final bool refreshPending;

  bool get pendingSubmission =>
      (jobId == null || jobId == 'pending') &&
      (submissionId != null || legacyPending);
  bool get legacyPending => jobId == 'pending';
  bool get scopeKnown => scope == 'all' || scope == 'path';

  _ScanRecord copyWith({
    String? jobId,
    String? submissionId,
    String? scope,
    String? path,
    bool clearPath = false,
    bool? generatePreviews,
    int? submittedAt,
    bool? refreshPending,
  }) => _ScanRecord(
    jobId: jobId ?? this.jobId,
    submissionId: submissionId ?? this.submissionId,
    scope: scope ?? this.scope,
    path: clearPath ? null : path ?? this.path,
    generatePreviews: generatePreviews ?? this.generatePreviews,
    submittedAt: submittedAt ?? this.submittedAt,
    refreshPending: refreshPending ?? this.refreshPending,
  );

  Map<String, dynamic> toJson() => {
    'v': 2,
    'jobId': jobId,
    'submissionId': submissionId,
    'scope': scope,
    'path': path,
    'generatePreviews': generatePreviews,
    'submittedAt': submittedAt,
    'refreshPending': refreshPending,
  };

  static _ScanRecord? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (raw == 'pending') {
      return const _ScanRecord(jobId: 'pending', scope: 'unknown');
    }
    // Legacy value: a persisted job ID.
    return _ScanRecord(jobId: raw, scope: 'unknown');
  }

  static _ScanRecord? fromMeta(String? primary, String? meta) {
    if (primary == null || primary.isEmpty) return null;
    final base = parse(primary)!;
    if (meta == null || meta.isEmpty) return base;
    try {
      final json = jsonDecode(meta) as Map<String, dynamic>;
      if (json['v'] != 2) return base;
      if (json['jobId'] != primary) return base;
      final scope = json['scope'] as String? ?? 'unknown';
      final path = json['path'] as String?;
      return _ScanRecord(
        jobId: primary == 'pending' ? 'pending' : primary,
        submissionId: json['submissionId'] as String?,
        scope: const ['all', 'path'].contains(scope)
            ? (scope == 'path' && path == null ? 'unknown' : scope)
            : 'unknown',
        path: path,
        generatePreviews: json['generatePreviews'] == true,
        submittedAt: (json['submittedAt'] as num?)?.round(),
        refreshPending: json['refreshPending'] == true,
      );
    } catch (_) {
      return base;
    }
  }
}

class ScanController extends Notifier<ScanState> {
  StashApiClient? _api;
  String? _serverId;
  Timer? _timer;
  int _generation = 0;
  bool _polling = false;
  bool _foreground = true;
  int _submissionCounter = 0;
  Future<void> _recordQueue = Future<void>.value();

  String _key(String id) => 'scan_job_v1_$id';
  String _metaKey(String id) => 'scan_job_meta_v1_$id';

  Future<T> _serializeRecord<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _recordQueue;
    _recordQueue = completer.future.then<void>((_) {}, onError: (_) {});
    previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<_ScanRecord?> _readRecord(String serverId) async {
    final preferences = await SharedPreferences.getInstance();
    return _ScanRecord.fromMeta(
      preferences.getString(_key(serverId)),
      preferences.getString(_metaKey(serverId)),
    );
  }

  Future<void> _writeRecord(String serverId, _ScanRecord record) =>
      _serializeRecord(() async {
        final preferences = await SharedPreferences.getInstance();
        await preferences.setString(
          _key(serverId),
          record.jobId == null || record.jobId == 'pending'
              ? 'pending'
              : record.jobId!,
        );
        await preferences.setString(
          _metaKey(serverId),
          jsonEncode(record.toJson()..['jobId'] = record.jobId ?? 'pending'),
        );
      });

  Future<void> _removeRecord(String serverId, {String? onlyIfJobId}) =>
      _serializeRecord(() async {
        final preferences = await SharedPreferences.getInstance();
        if (onlyIfJobId != null) {
          final current = await _readRecord(serverId);
          if (current == null || current.jobId != onlyIfJobId) return;
        }
        await preferences.remove(_key(serverId));
        await preferences.remove(_metaKey(serverId));
      });

  @override
  ScanState build() {
    _api = ref.watch(stashApiProvider);
    _serverId = ref.watch(activeServerSessionProvider)?.id;
    final generation = ++_generation;
    _timer?.cancel();
    _polling = false;
    final lifecycle = AppLifecycleListener(
      onStateChange: (status) {
        _foreground = status == AppLifecycleState.resumed;
        if (!_foreground) {
          _timer?.cancel();
        } else {
          unawaited(check());
        }
      },
    );
    ref.onDispose(() {
      _generation++;
      _timer?.cancel();
      lifecycle.dispose();
    });
    if (_api != null) Future.microtask(() => _restore(generation));
    return ScanState(busy: _api != null);
  }

  Future<void> _restore(int generation) async {
    final id = _serverId;
    if (id == null) return;
    try {
      final record = await _readRecord(id);
      if (generation != _generation) return;
      if (record == null) {
        state = const ScanState();
        await check();
        return;
      }
      if (record.refreshPending) {
        state = ScanState(
          job: record.jobId == null
              ? null
              : ScanJob(
                  id: record.jobId!,
                  status: 'FINISHED',
                  description: '扫描完成',
                ),
          path: record.path,
          scopeKnown: record.scopeKnown,
        );
        await _refreshAfterScan(serverId: id, record: record);
        return;
      }
      final pending = record.pendingSubmission;
      state = ScanState(
        job: record.jobId != null && record.jobId != 'pending'
            ? ScanJob(
                id: record.jobId!,
                status: 'UNKNOWN',
                description: '恢复扫描状态',
              )
            : null,
        path: record.path,
        scopeKnown: record.scopeKnown,
        uncertain: pending,
      );
      if (pending) {
        // A pending submission may still be in flight; keep it unresolved.
        _schedule();
        await check();
      } else {
        await check();
      }
    } catch (error) {
      if (generation == _generation) {
        state = ScanState(error: '扫描状态暂不可用：$error');
      }
    }
  }

  Future<void> start({String? path, bool generatePreviews = false}) async {
    final api = _api;
    final serverId = _serverId;
    if (api == null || serverId == null) return;
    if (state.blocked || _polling) {
      state = state.copyWith(error: state.error ?? '正在检查或刷新扫描状态，请稍候再试。');
      return;
    }
    final index = ref.read(directoryProvider).index;
    if (path != null && index?.isArchivePath(path) == true) {
      state = state.copyWith(error: '压缩图库内目录不支持扫描，请返回上级目录。');
      return;
    }
    final generation = _generation;
    _timer?.cancel();
    final submissionId =
        '${DateTime.now().microsecondsSinceEpoch}-${++_submissionCounter}';
    state = ScanState(busy: true, path: path);
    var submitted = false;
    try {
      final jobs = await api.jobQueue();
      if (generation != _generation) return;
      final existing = jobs.where((j) => j.active && j.isScan).firstOrNull;
      if (existing != null) {
        state = ScanState(job: existing, scopeKnown: false);
        await _writeRecord(
          serverId,
          _ScanRecord(
            jobId: existing.id,
            scope: 'unknown',
            generatePreviews: generatePreviews,
            submittedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      } else {
        await _writeRecord(
          serverId,
          _ScanRecord(
            submissionId: submissionId,
            scope: path == null ? 'all' : 'path',
            path: path,
            generatePreviews: generatePreviews,
            submittedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        if (generation != _generation) {
          final current = await _readRecord(serverId);
          if (current?.submissionId == submissionId &&
              current?.pendingSubmission == true) {
            await _removeRecord(serverId, onlyIfJobId: 'pending');
          }
          return;
        }
        submitted = true;
        final jobId = await api.scan(
          path: path,
          generatePreviews: generatePreviews,
        );
        // Persist under the originating server even if the user switched servers.
        final current = await _readRecord(serverId);
        if (current?.submissionId == submissionId &&
            current?.pendingSubmission == true) {
          await _writeRecord(serverId, current!.copyWith(jobId: jobId));
        }
        if (generation != _generation) return;
        state = ScanState(
          job: ScanJob(id: jobId, status: 'READY', description: '扫描'),
          path: path,
          scopeKnown: true,
        );
        await check();
        return;
      }
      await check();
    } catch (error) {
      if (generation != _generation) {
        // A definitive failure belongs to the originating server and may be
        // cleared by its submission identity without touching newer records.
        if (submitted &&
            error is StashApiException &&
            !error.requestMayHaveSucceeded) {
          final current = await _readRecord(serverId);
          if (current?.submissionId == submissionId) {
            await _removeRecord(serverId, onlyIfJobId: 'pending');
          }
        }
        return;
      }
      final uncertain =
          submitted &&
          (error is! StashApiException || error.requestMayHaveSucceeded);
      state = ScanState(
        path: path,
        scopeKnown: true,
        uncertain: uncertain,
        error: uncertain ? '提交结果待确认：$error。请检查状态后再试。' : error.toString(),
      );
      if (uncertain) {
        _schedule();
      } else {
        final current = await _readRecord(serverId);
        if (current?.submissionId == submissionId) {
          await _removeRecord(serverId);
        }
      }
    }
  }

  Future<void> check() async {
    final api = _api;
    final serverId = _serverId;
    if (api == null || serverId == null || _polling || state.busy) return;
    final generation = _generation;
    _polling = true;
    if (!state.checking) state = state.copyWith(checking: true);
    try {
      ScanJob? job;
      var previous = state.job;
      if (previous == null) {
        final record = await _readRecord(serverId);
        if (record?.jobId != null && record!.jobId != 'pending') {
          previous = ScanJob(
            id: record.jobId!,
            status: 'UNKNOWN',
            description: '恢复扫描状态',
          );
        }
      }
      if (previous != null) {
        job = await api.findJob(previous.id);
      }
      if (generation != _generation) return;
      var adoptedDifferent = false;
      if (previous == null || job == null) {
        final jobs = await api.jobQueue();
        if (generation != _generation) return;
        job = jobs.where((j) => j.active && j.isScan).firstOrNull;
        adoptedDifferent =
            job != null && (previous == null || job.id != previous.id);
        if (job != null && previous == null) {
          state = state.copyWith(scopeKnown: false, clearPath: true);
        }
      }
      if (generation != _generation) return;
      if (job == null && previous != null) {
        final record = await _readRecord(serverId);
        if (record?.pendingSubmission == true) {
          // Queue reads cannot prove a pending submission succeeded or failed.
          state = ScanState(
            job: null,
            path: state.path,
            scopeKnown: state.scopeKnown,
            uncertain: true,
            error: '未发现正在运行的扫描。若曾提交，请刷新列表核对；需要时可重新扫描。',
            refreshError: state.refreshError,
          );
          _schedule();
          return;
        }
        state = ScanState(
          job: ScanJob(
            id: previous.id,
            status: 'UNKNOWN',
            description: previous.description,
          ),
          path: state.path,
          scopeKnown: state.scopeKnown,
          error: '服务器已无此任务记录，无法确认完成状态。请刷新列表核对，需要时可重新扫描。',
          refreshError: state.refreshError,
        );
        await _removeRecord(serverId, onlyIfJobId: previous.id);
        _schedule();
      } else if (job == null && state.uncertain) {
        // Keep the pending record unresolved and continue foreground polling.
        state = ScanState(
          path: state.path,
          scopeKnown: state.scopeKnown,
          uncertain: true,
          error: '未发现正在运行的扫描。若曾提交，请刷新列表核对；需要时可重新扫描。',
        );
        _schedule();
      } else {
        final finishedNow =
            job?.status == 'FINISHED' && previous?.status != 'FINISHED';
        final newScopeKnown = adoptedDifferent ? false : state.scopeKnown;
        final newPath = adoptedDifferent ? null : state.path;
        state = ScanState(
          job: job,
          path: newPath,
          scopeKnown: newScopeKnown,
          refreshError: (job?.id == previous?.id || adoptedDifferent)
              ? state.refreshError
              : (job == null ? state.refreshError : null),
        );
        if (job != null &&
            job.status != 'FINISHED' &&
            job.status != 'FAILED' &&
            job.status != 'CANCELLED') {
          if (adoptedDifferent) {
            await _writeRecord(
              serverId,
              _ScanRecord(
                jobId: job.id,
                scope: 'unknown',
                submittedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            );
          } else {
            final record = await _readRecord(serverId);
            if (record != null) {
              if (record.jobId != job.id) {
                await _writeRecord(serverId, record.copyWith(jobId: job.id));
              }
            } else {
              await _writeRecord(
                serverId,
                _ScanRecord(
                  jobId: job.id,
                  scope: 'unknown',
                  submittedAt: DateTime.now().millisecondsSinceEpoch,
                ),
              );
            }
          }
        } else if (job != null && !finishedNow && state.refreshError == null) {
          await _removeRecord(serverId, onlyIfJobId: job.id);
        }
        if (finishedNow) {
          final record = await _readRecord(serverId);
          if (record != null) {
            await _writeRecord(serverId, record.copyWith(refreshPending: true));
          }
          await _refreshAfterScan(
            serverId: serverId,
            record:
                record ??
                _ScanRecord(
                  jobId: job!.id,
                  scope: 'unknown',
                  refreshPending: true,
                ),
          );
        }
      }
    } catch (error) {
      if (generation == _generation) {
        final unresolved = state.job != null || state.uncertain;
        state = ScanState(
          job: state.job,
          path: state.path,
          scopeKnown: state.scopeKnown,
          uncertain: state.uncertain || unresolved,
          refreshError: state.refreshError,
          error: '暂时无法读取扫描状态：$error。服务器任务可能仍在运行。',
        );
      }
    } finally {
      if (generation == _generation) {
        _polling = false;
        if (state.checking) state = state.copyWith(checking: false);
        _schedule();
      }
    }
  }

  Future<void> _refreshAfterScan({
    required String serverId,
    required _ScanRecord record,
  }) async {
    final generation = _generation;
    if (!state.refreshing) state = state.copyWith(refreshing: true);
    await refreshMedia();
    if (generation != _generation) return;
    final failed = state.refreshError != null;
    if (failed) {
      // Keep the record so the next start/retry only refreshes the lists.
      final current = await _readRecord(serverId);
      if (current != null) {
        await _writeRecord(serverId, current.copyWith(refreshPending: true));
      }
    } else {
      await _removeRecord(serverId, onlyIfJobId: record.jobId);
    }
    if (state.refreshing) state = state.copyWith(refreshing: false);
  }

  Future<void> refreshMedia() async {
    final generation = _generation;
    ref.invalidate(recentScenesProvider);
    ref.invalidate(continueWatchingProvider);
    ref.invalidate(recommendedScenesProvider);
    ref.invalidate(featuredSceneProvider);
    ref.invalidate(sceneProvider);
    ref.invalidate(tagsProvider);
    ref.invalidate(searchControllerProvider);
    ref.invalidate(favoriteScenesProvider);
    final directories = ref.read(directoryProvider.notifier);
    await Future.wait([
      directories.refreshAfterScan(),
      ref.read(libraryProvider.notifier).refresh(),
    ]);
    if (generation != _generation) return;
    final directoryError = ref.read(directoryProvider).error;
    final libraryError = ref.read(libraryProvider).hasError;
    state = state.copyWith(
      refreshError: directoryError != null || libraryError
          ? '扫描已完成，部分列表刷新失败，请重试刷新。'
          : null,
      clearRefreshError: directoryError == null && !libraryError,
    );
  }

  /// Clears an unresolved pending submission after the user has checked the
  /// server and confirmed no scan task is running. Never resubmits a scan.
  Future<void> resolvePending() async {
    final serverId = _serverId;
    if (serverId == null || state.refreshing || state.busy) return;
    await _removeRecord(serverId, onlyIfJobId: 'pending');
    if (!state.uncertain && state.job == null) return;
    state = const ScanState(scopeKnown: false, error: '已解除待确认记录；需要扫描时请重新选择范围。');
    _timer?.cancel();
  }

  Future<void> retryRefresh() async {
    final serverId = _serverId;
    if (serverId == null || state.refreshing) return;
    if (state.refreshError != null) {
      final record = await _readRecord(serverId);
      if (record?.refreshPending == true) {
        await _refreshAfterScan(serverId: serverId, record: record!);
        return;
      }
    }
    await refreshMedia();
  }

  void _schedule() {
    _timer?.cancel();
    final active =
        state.job?.active == true ||
        state.uncertain ||
        state.job?.status == 'UNKNOWN';
    if (_foreground && active && !state.refreshing) {
      _timer = Timer(const Duration(seconds: 4), () => unawaited(check()));
    }
  }
}
