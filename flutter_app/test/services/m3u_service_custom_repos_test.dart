import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_viewer/services/fmstream_service.dart';
import 'package:tv_viewer/services/m3u_service.dart';
import 'package:tv_viewer/services/settings_service.dart';

// Resolver regressions based on contributor PR #343; fetch-level tests also
// exercise duplicate URLs and persisted removal/reset behavior without network.
void main() {
  final settings = SettingsService.instance;
  const firstRepo = 'https://example.com/first.m3u';
  const secondRepo = 'https://example.com/second.m3u';
  const firstStream = 'https://example.com/first-stream.m3u8';
  const secondStream = 'https://example.com/second-stream.m3u8';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await settings.initialize();
  });

  test('uses defaults when repositories have not been customized', () async {
    expect(
      await M3UService.resolveRepositories(),
      equals(M3UService.defaultRepositories),
    );
    expect(
      await M3UService.resolveRepositories(includeAdult: true),
      equals([
        ...M3UService.defaultRepositories,
        ...M3UService.adultRepositories,
      ]),
    );
  });

  test(
    'saved custom repositories replace defaults and survive reinitialization',
    () async {
      await settings.setCustomRepos([firstRepo]);
      await settings.initialize();
      expect(await M3UService.resolveRepositories(), equals([firstRepo]));
    },
  );

  test(
    'adult sources are appended only when requested and deduplicated',
    () async {
      await settings.setCustomRepos([firstRepo, firstRepo]);
      expect(await M3UService.resolveRepositories(), equals([firstRepo]));
      expect(
        await M3UService.resolveRepositories(includeAdult: true),
        equals([firstRepo, ...M3UService.adultRepositories]),
      );

      await settings.setCustomRepos([
        firstRepo,
        M3UService.adultRepositories.first,
        firstRepo,
      ]);
      expect(
        await M3UService.resolveRepositories(includeAdult: true),
        equals([firstRepo, ...M3UService.adultRepositories]),
      );
    },
  );

  test('empty custom list remains empty until reset to defaults', () async {
    await settings.setCustomRepos([]);
    expect(await M3UService.resolveRepositories(), isEmpty);
    expect(
      await M3UService.resolveRepositories(includeAdult: true),
      equals(M3UService.adultRepositories),
    );
    await settings.clearCustomRepos();
    expect(
      await M3UService.resolveRepositories(),
      equals(M3UService.defaultRepositories),
    );
  });

  for (final malformed in <Object>['not-json', '{}', '[1]', true]) {
    test(
      'malformed stored repositories ($malformed) fall back to defaults',
      () async {
        SharedPreferences.setMockInitialValues({'custom_repos': malformed});
        await settings.initialize();
        expect(
          await M3UService.resolveRepositories(),
          equals(M3UService.defaultRepositories),
        );
      },
    );
  }

  test(
    'fetch uses saved repositories once and preserves channel URL priority',
    () async {
      await settings.setCustomRepos([firstRepo, firstRepo, secondRepo]);
      final requests = <String>[];
      final progress = <List<int>>[];
      final verified = M3UService.customChannels.first;
      final client = MockClient((request) async {
        final url = request.url.toString();
        requests.add(url);
        if (url == firstRepo || url == secondRepo) {
          return http.Response(
            '#EXTM3U\n'
            '#EXTINF:-1,Unique Fixture\n$firstStream\n'
            '#EXTINF:-1,Duplicate Fixture\n$firstStream\n'
            '#EXTINF:-1,Stale Fixture\n${verified['url']}\n',
            200,
          );
        }
        if (url == FMStreamService.fmstreamDirectoryUrl) {
          return http.Response('<html></html>', 200);
        }
        return http.Response('[]', 200);
      });

      await http.runWithClient(() async {
        final channels = await M3UService.fetchAllChannels(
          onProgress: (current, total) => progress.add([current, total]),
        );
        expect(requests.where((url) => url == firstRepo), hasLength(1));
        expect(requests.where((url) => url == secondRepo), hasLength(1));
        expect(requests, isNot(contains(M3UService.defaultRepositories.first)));
        expect(requests.where(M3UService.adultRepositories.contains), isEmpty);
        expect(
          progress,
          equals([
            [0, 2],
            [1, 2],
            [2, 2],
          ]),
        );
        expect(
          channels.where((ch) => ch.urls.contains(firstStream)),
          hasLength(1),
        );
        expect(
          channels.singleWhere((ch) => ch.urls.contains(verified['url'])).name,
          verified['name'],
        );
      }, () => client);
    },
  );

  test(
    'refresh rereads saved removals, empty list, and reset to defaults',
    () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        requests.add(url);
        if (url == FMStreamService.fmstreamDirectoryUrl) {
          return http.Response('<html></html>', 200);
        }
        if (url == firstRepo ||
            url == secondRepo ||
            M3UService.defaultRepositories.contains(url) ||
            M3UService.adultRepositories.contains(url)) {
          final stream = url == secondRepo ? secondStream : firstStream;
          final name = url == secondRepo ? 'Second Fixture' : 'First Fixture';
          return http.Response('#EXTM3U\n#EXTINF:-1,$name\n$stream\n', 200);
        }
        return http.Response('[]', 200);
      });

      await http.runWithClient(() async {
        await settings.setCustomRepos([firstRepo, secondRepo]);
        var channels = await M3UService.fetchAllChannels();
        expect(channels.any((ch) => ch.urls.contains(secondStream)), isTrue);

        requests.clear();
        await settings.setCustomRepos([firstRepo]);
        channels = await M3UService.fetchAllChannels();
        expect(requests, contains(firstRepo));
        expect(requests, isNot(contains(secondRepo)));
        expect(channels.any((ch) => ch.urls.contains(secondStream)), isFalse);

        requests.clear();
        await settings.setCustomRepos([]);
        channels = await M3UService.fetchAllChannels();
        expect(requests, isNot(contains(firstRepo)));
        expect(
          requests.where(M3UService.defaultRepositories.contains),
          isEmpty,
        );
        expect(channels.any((ch) => ch.urls.contains(firstStream)), isFalse);
        expect(channels, isNotEmpty); // Built-in verified channels remain.

        requests.clear();
        await settings.clearCustomRepos();
        await M3UService.fetchAllChannels(includeAdult: true);
        expect(
          requests.where(M3UService.defaultRepositories.contains),
          equals(M3UService.defaultRepositories),
        );
        expect(
          requests.where(M3UService.adultRepositories.contains),
          equals(M3UService.adultRepositories),
        );
        expect(requests, isNot(contains(firstRepo)));
        expect(requests, isNot(contains(secondRepo)));
      }, () => client);
    },
  );
}
