import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stash_mobile/core/network/stash_api_client.dart';
import 'package:stash_mobile/core/server/server_session.dart';
import 'package:stash_mobile/features/directories/directory_providers.dart';
import 'package:stash_mobile/features/scanning/scan_provider.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/providers.dart';

class _Api extends StashApiClient {
  _Api() : super(baseUrl: 'http://test.test', apiKey: 'test-only');
  int searchCalls = 0;
  int continuingCalls = 0;
  final searchQueries = <String?>[];

  @override
  Future<List<ScanJob>> jobQueue() async => const [];

  @override
  Future<ScanJob?> findJob(String id) async => null;

  @override
  Future<ScenePage> findScenes({
    int page = 1,
    int perPage = 30,
    String? query,
    String sort = 'created_at',
    String direction = 'DESC',
    String? tagId,
    Map<String, dynamic>? sceneFilter,
  }) async {
    if (sort == 'last_played_at') {
      continuingCalls++;
      return const ScenePage(items: [], total: 0);
    }
    if (query != null) {
      searchCalls++;
      searchQueries.add(query);
    }
    return const ScenePage(items: [], total: 0);
  }
}

class _CountingDirectory extends DirectoryController {
  @override
  DirectoryState build() => const DirectoryState(loading: false);

  @override
  Future<void> refreshAfterScan() async {}
}

class _CountingLibrary extends LibraryController {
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
  Future<void> refresh() async {}
}

ServerSession _session() => const ServerSession(
  server: SavedServer(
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
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  test('refreshMedia invalidates search results and continue watching', () async {
    final api = _Api();
    final container = ProviderContainer(
      overrides: [
        activeServerSessionProvider.overrideWith((ref) => _session()),
        stashApiProvider.overrideWith((ref) => api),
        directoryProvider.overrideWith(_CountingDirectory.new),
        libraryProvider.overrideWith(_CountingLibrary.new),
      ],
    );
    addTearDown(container.dispose);

    final searchSub = container.listen(
      searchControllerProvider('alpha'),
      (_, _) {},
    );
    final continueSub = container.listen(continueWatchingProvider, (_, _) {});
    final scanSub = container.listen(scanProvider, (_, _) {});
    addTearDown(searchSub.close);
    addTearDown(continueSub.close);
    addTearDown(scanSub.close);
    await _settle();

    final initialSearches = api.searchCalls;
    final initialContinuing = api.continuingCalls;
    expect(initialSearches, 1);
    expect(initialContinuing, 1);

    await container.read(scanProvider.notifier).refreshMedia();
    await _settle();

    expect(api.searchCalls, initialSearches + 1);
    expect(api.continuingCalls, initialContinuing + 1);
    expect(api.searchQueries.last, 'alpha');
  });
}
