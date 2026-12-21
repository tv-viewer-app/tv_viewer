import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_viewer/services/m3u_service.dart';
import 'package:tv_viewer/services/settings_service.dart';

/// Regression tests for custom M3U repository handling.
///
/// The repository management screen persists the user's custom repository
/// list through SettingsService.getCustomRepos()/setCustomRepos(), but
/// M3UService.fetchAllChannels() historically always fetched the hard-coded
/// default repositories and silently ignored the user's list.
void main() {
  final settings = SettingsService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await settings.initialize();
  });

  test('resolveRepositories falls back to default repositories when not customized',
      () async {
    final repos = await M3UService.resolveRepositories();

    expect(repos, equals(M3UService.defaultRepositories));
  });

  test('resolveRepositories uses custom repositories saved in settings',
      () async {
    const custom = ['https://example.com/my-playlist.m3u'];
    await settings.setCustomRepos(custom);

    final repos = await M3UService.resolveRepositories();

    expect(repos, equals(custom));
    expect(repos, isNot(contains('https://iptv-org.github.io/iptv/index.m3u')));
  });

  test('resolveRepositories appends adult repositories when includeAdult is true',
      () async {
    const custom = ['https://example.com/my-playlist.m3u'];
    await settings.setCustomRepos(custom);

    final repos = await M3UService.resolveRepositories(includeAdult: true);

    expect(repos, contains('https://example.com/my-playlist.m3u'));
    expect(repos, containsAll(M3UService.adultRepositories));
  });

  test('resolveRepositories falls back to defaults when stored custom repos are malformed',
      () async {
    SharedPreferences.setMockInitialValues({'custom_repos': 'not-json'});
    await settings.initialize();

    final repos = await M3UService.resolveRepositories();

    expect(repos, equals(M3UService.defaultRepositories));
  });
}