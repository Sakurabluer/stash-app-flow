import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_index.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  int configCalls = 0;
  int submissions = 0;
  final findJobCalls = <String>[];
  String jobStatus = 'RUNNING';
  Completer<void>? blockRound;
  int blockedRound = 0;
  int failingRound = 0;

  @override
  Future<ScanConfiguration> scanConfiguration() async {
    configCalls++;
    if (configCalls == blockedRound) {
      await blockRound!.future;
    }
    return const ScanConfiguration(roots: ['/media'], generateCovers: false);
  }

  ({List<DirectoryVideo> videos, int total}) _videos() => (
    videos: [
      DirectoryVideo(id: 'old', createdAt: '', paths: ['/media/old.mp4']),
    ],
    total: 1,
  );

  @override
  Future<({List<DirectoryVideo> videos, int total})> directoryPage(
    int page,
  ) async {
    if (configCalls == failingRound) {
      throw const StashApiException('offline');
    }
    return _videos();
  }

  @override
  Future<({List<ServerFolder> folders, int total})> folderPage(int page) async {
    if (configCalls == failingRound) {
      throw const StashApiException('offline');
    }
    return (
      folders: const [ServerFolder(id: '1', path: '/media')],
      total: 1,
    );
  }

  @override
  Future<List<ScanJob>> jobQueue() async => const [];

  @override
  Future<ScanJob?> findJob(String id) async {
    findJobCalls.add(id);
    return ScanJob(id: id, status: jobStatus, description: 'Scanning');
  }

  @override
  Future<String> scan({String? path, bool generatePreviews = false}) async {
    submissions++;
    return 'submitted';
  }

  @override
  Future<ScenePage> findScenes({
    int page = 1,
    int perPage = 30,
    String? query,
    String sort = 'created_at',
    String direction = 'DESC',
    String? tagId,
    Map<String, dynamic>? sceneFilter,
  }) async => const ScenePage(items: [], total: 0);
}

class _CountingLibrary extends LibraryController {
  int refreshes = 0;

  @override
  Future<LibraryState> build() async => const LibraryState(
    items: [],
    total: 0,
    page: 1,
    isLoadingMore: false,
    sort: 'created_at',
    direction: 'DESC',
  );

  @override
  Future<void> refresh() async {
    refreshes++;
  }
}

ServerSession _session() => ServerSession(
  server: const SavedServer(
    id: 'a',
    name: 'a',
    baseUrl: 'http://test.test',
    version: '0.31.1',
    sceneCount: 0,
    tagCount: 0,
  ),
  apiKey: 'test-only',
);

Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not met before timeout');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeApi api;
  late _CountingLibrary library;

  setUp(() {
    api = _FakeApi();
    library = _CountingLibrary();
    final snapshot = jsonEncode({
      'videos': [
        {'id': 'old', 'created_at': '', 'files': [{'path': '/media/old.mp4'}]},
      ],
      'roots': ['/media'],
      'updatedAt': DateTime.utc(2026, 1, 1).toIso8601String(),
      'folders': [
        {'id': '1', 'path': '/media', 'archive': false},
      ],
    });
    SharedPreferences.setMockInitialValues({
      'scan_job_v1_a': 'job-1',
      'directory_index_v2_a': snapshot,
    });
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  test(
    'scan completion waits for the post-scan directory round and reports its failure',
    () async {
      final container = ProviderContainer(
        overrides: [
          activeServerSessionProvider.overrideWith((ref) => _session()),
          stashApiProvider.overrideWith((ref) => api),
          libraryProvider.overrideWith(() => library),
        ],
      );
      addTearDown(container.dispose);
      final dirSub = container.listen(directoryProvider, (_, _) {});
      final scanSub = container.listen(scanProvider, (_, _) {});
      addTearDown(dirSub.close);
      addTearDown(scanSub.close);

      // Initial restore: round 1 completes and keeps the seeded snapshot.
      await _waitFor(
        () =>
            api.configCalls == 1 &&
            container.read(directoryProvider).index != null &&
            !container.read(directoryProvider).loading &&
            container.read(scanProvider).job?.status == 'RUNNING',
      );
      await _settle();
      expect(api.configCalls, 1);
      expect(container.read(directoryProvider).index?.videos.keys, ['old']);
      expect(container.read(directoryProvider).error, isNull);
      expect(container.read(scanProvider).job?.status, 'RUNNING');

      // Second round in flight, blocked.
      api.blockedRound = 2;
      api.blockRound = Completer<void>();
      final secondRound = container.read(directoryProvider.notifier).refresh();
      await _settle();
      expect(api.configCalls, 2);
      expect(container.read(directoryProvider).loading, isTrue);

      // Scan finishes while round 2 is still in flight; the appended round fails.
      api.failingRound = 3;
      api.jobStatus = 'FINISHED';
      final check = container.read(scanProvider.notifier).check();
      await _settle();
      api.blockRound!.complete();
      await Future.wait([secondRound, check]);
      await _waitFor(() => container.read(scanProvider).refreshing == false && api.configCalls >= 3);
      await _settle();

      expect(api.configCalls, 3);
      final scan = container.read(scanProvider);
      expect(
        scan.refreshError,
        isNotNull,
        reason: 'failure of the post-scan directory round must be surfaced',
      );
      final directory = container.read(directoryProvider);
      expect(directory.error, isNotNull);
      expect(
        directory.index?.videos.keys,
        ['old'],
        reason: 'the previous complete snapshot must be kept on failure',
      );

      // Retry only refreshes lists and directories, without touching scan jobs.
      final findJobCallsBefore = api.findJobCalls.length;
      api.failingRound = 0;
      await container.read(scanProvider.notifier).retryRefresh();
      await _waitFor(
        () =>
            api.configCalls == 4 &&
            container.read(scanProvider).refreshError == null &&
            container.read(directoryProvider).error == null,
      );
      await _settle();

      expect(api.configCalls, 4);
      expect(api.findJobCalls.length, findJobCallsBefore);
      expect(api.submissions, 0);
      expect(library.refreshes, greaterThanOrEqualTo(2));
      expect(container.read(scanProvider).refreshError, isNull);
      expect(container.read(directoryProvider).error, isNull);
      expect(container.read(directoryProvider).index?.videos.keys, ['old']);
    },
  );
}
