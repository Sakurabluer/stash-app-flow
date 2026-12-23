import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/features/scanning/scan_widgets.dart';
import 'package:stash_mobile/shared/providers.dart';

class _FakeApi extends StashApiClient {
  _FakeApi() : super(baseUrl: 'http://test.test', apiKey: 'test-only');

  int submissions = 0;
  int jobQueueCalls = 0;
  final findJobCalls = <String>[];
  Future<ScanJob?> Function(String id)? onFindJob;
  List<ScanJob> queue = [];

  @override
  Future<List<ScanJob>> jobQueue() async {
    jobQueueCalls++;
    return queue;
  }

  @override
  Future<ScanJob?> findJob(String id) async {
    findJobCalls.add(id);
    return onFindJob!(id);
  }

  @override
  Future<String> scan({String? path, bool generatePreviews = false}) async {
    submissions++;
    return 'new-job';
  }
}

class _CountingDirectory extends DirectoryController {
  int refreshes = 0;

  @override
  DirectoryState build() => const DirectoryState(loading: false);

  @override
  Future<void> refresh() async {
    refreshes++;
  }

  @override
  Future<void> refreshAfterScan() async {
    refreshes++;
  }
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

List<Override> _overrides(_FakeApi api, _CountingDirectory dir, _CountingLibrary lib) => [
  activeServerSessionProvider.overrideWith((ref) => _session()),
  stashApiProvider.overrideWith((ref) => api),
  directoryProvider.overrideWith(() => dir),
  libraryProvider.overrideWith(() => lib),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeApi api;
  late _CountingDirectory dir;
  late _CountingLibrary lib;

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({'scan_job_v1_a': 'old-job'});
    api = _FakeApi();
    dir = _CountingDirectory();
    lib = _CountingLibrary();
  });

  tearDown(() {
    SharedPreferences.resetStatic();
  });

  testWidgets(
    'restore keeps polling after first lookup failure, tracks to FINISHED, never resubmits',
    (tester) async {
      api.onFindJob = (id) async {
        if (api.findJobCalls.length == 1) {
          throw const StashApiException('offline');
        }
        if (api.findJobCalls.length == 2) {
          return ScanJob(id: id, status: 'RUNNING', description: 'Scanning');
        }
        return ScanJob(id: id, status: 'FINISHED', description: 'Scanning');
      };

      final container = ProviderContainer(overrides: _overrides(api, dir, lib));
      addTearDown(container.dispose);
      final sub = container.listen(scanProvider, (_, _) {});
      addTearDown(sub.close);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      var state = container.read(scanProvider);
      expect(api.findJobCalls, ['old-job']);
      expect(state.job?.id, 'old-job');
      expect(state.uncertain, isTrue);
      expect(state.blocked, isTrue, reason: 'unknown/failed lookup must block resubmission');
      expect(api.submissions, 0);
      expect(lib.refreshes, 0);

      // Poll continues automatically in foreground after the 4 second interval.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 20));
      expect(api.findJobCalls.length, greaterThanOrEqualTo(2));
      state = container.read(scanProvider);
      expect(state.job?.status, 'RUNNING');
      expect(api.submissions, 0);
      expect(lib.refreshes, 0);

      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      state = container.read(scanProvider);
      expect(state.job?.status, 'FINISHED');
      expect(api.submissions, 0, reason: 'restoration must never auto-submit a scan');
      expect(lib.refreshes, 1);
      expect(dir.refreshes, 1);
    },
  );

  testWidgets(
    'the same FINISHED task triggers refresh only once across cold starts',
    (tester) async {
      api.onFindJob = (id) async =>
          ScanJob(id: id, status: 'FINISHED', description: 'Scanning');

      final first = ProviderContainer(overrides: _overrides(api, dir, lib));
      final sub1 = first.listen(scanProvider, (_, _) {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      sub1.close();
      first.dispose();

      expect(lib.refreshes, 1);
      expect(dir.refreshes, 1);

      // Cold start with the persisted store left by the first launch.
      SharedPreferences.resetStatic();
      final second = ProviderContainer(overrides: _overrides(api, dir, lib));
      addTearDown(second.dispose);
      final sub2 = second.listen(scanProvider, (_, _) {});
      addTearDown(sub2.close);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      expect(
        lib.refreshes,
        1,
        reason: 'a processed FINISHED task must not refresh again on restart',
      );
      expect(dir.refreshes, 1);
    },
  );

  testWidgets(
    'legacy failed task with unknown scope exposes scope info and does not default to full library',
    (tester) async {
      api.onFindJob = (id) async => ScanJob(
        id: id,
        status: 'FAILED',
        description: 'Scanning',
        error: 'Disk unavailable',
      );

      final container = ProviderContainer(overrides: _overrides(api, dir, lib));
      addTearDown(container.dispose);
      final sub = container.listen(scanProvider, (_, _) {});
      addTearDown(sub.close);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      final state = container.read(scanProvider);
      expect(state.job?.status, 'FAILED');
      expect(state.path, isNull);
      expect(
        state.scopeKnown,
        isFalse,
        reason: 'a legacy job id record cannot claim a full-library scope',
      );
      expect(api.submissions, 0);
    },
  );

  testWidgets(
    'rescan action for a failed unknown-scope task asks to choose scope instead of full library',
    (tester) async {
      api.onFindJob = (id) async => ScanJob(
        id: id,
        status: 'FAILED',
        description: 'Scanning',
        error: 'Disk unavailable',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(api, dir, lib),
          child: const MaterialApp(
            home: Scaffold(body: ScanStatusCard()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      await tester.tap(find.byTooltip('展开详情'));
      await tester.pump();
      await tester.tap(find.text('重新扫描'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(find.text('扫描媒体库'), findsNothing);
      expect(find.textContaining('无法确认'), findsOneWidget);
      expect(api.submissions, 0);

      await tester.tap(find.text('取消'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
