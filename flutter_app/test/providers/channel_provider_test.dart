import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_viewer/repositories/channel_repository.dart';
import 'package:tv_viewer/providers/channel_provider.dart';
import 'package:tv_viewer/models/channel.dart';
import 'package:tv_viewer/services/shared_db_service.dart';
import 'package:tv_viewer/services/settings_service.dart';

class _ScanRepository extends Fake implements ChannelRepository {
  _ScanRepository(this.check);

  final Future<bool> Function(String) check;
  final calls = <String>[];
  final cached = <List<Channel>>[];
  List<Channel> fetched = [];
  Completer<void>? cacheGate;
  final cacheStarted = Completer<void>();

  @override
  Future<bool> validateChannelStream(String url) {
    calls.add(url);
    return check(url);
  }

  @override
  Future<List<Channel>> fetchChannels({
    void Function(int current, int total)? onProgress,
  }) async => List<Channel>.from(fetched);

  @override
  Future<bool> cacheChannels(List<Channel> channels) async {
    cached.add(List<Channel>.from(channels));
    if (!cacheStarted.isCompleted) cacheStarted.complete();
    if (cacheGate != null) await cacheGate!.future;
    return true;
  }
}

Future<void> _withScanProvider(
  _ScanRepository repository,
  List<Channel> channels,
  Future<void> Function(ChannelProvider, List<String>) body, {
  bool sharing = false,
  bool disposeAtEnd = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  await SettingsService.instance.initialize();
  await SettingsService.instance.setCommunityChannelSharingEnabled(sharing);
  await GetIt.instance.reset();
  GetIt.instance.registerSingleton<ChannelRepository>(repository);
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(connectivity, (_) async => ['wifi']);
  final provider = ChannelProvider()..setChannelsForTesting(channels);
  final uploadedHashes = <String>[];
  final client = MockClient((request) async {
    if (request.method == 'POST') {
      uploadedHashes.addAll((jsonDecode(request.body) as List)
          .map((result) => result['url_hash'] as String));
      return http.Response('', 201);
    }
    return http.Response('[]', 200);
  });
  try {
    await http.runWithClient(() => body(provider, uploadedHashes), () => client);
  } finally {
    if (disposeAtEnd) provider.dispose();
    messenger.setMockMethodCallHandler(connectivity, null);
    await GetIt.instance.reset();
  }
}

/// Unit tests for ChannelProvider
/// Coverage: Filtering logic, state management, search functionality
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Filtered channel scanning and refresh', () {
    test('keeps the initial filter scope and uploads only checked URLs', () async {
      final started = Completer<void>();
      final pending = Completer<bool>();
      var first = true;
      final repository = _ScanRepository((url) async {
        if (first) {
          first = false;
          started.complete();
          return pending.future;
        }
        return true;
      });
      final channels = [
        Channel(name: 'US one', url: 'https://example.test/a', country: 'US'),
        Channel(name: 'UK one', url: 'https://example.test/b', country: 'UK'),
        Channel(name: 'US two', url: 'https://example.test/c', country: 'US'),
      ];
      await _withScanProvider(repository, channels, (provider, uploaded) async {
        provider.setCountry('US');
        final scan = provider.validateChannels();
        await started.future;
        provider.setCountry('UK');
        pending.complete(false);
        await scan;
        await Future<void>.delayed(Duration.zero);
        expect(repository.calls.toSet(), {channels[0].url, channels[2].url});
        expect(provider.scanTotal, 2);
        expect(provider.scanProgress, 2);
        expect(provider.allChannels[1].lastChecked, isNull);
        if (SharedDbService.isConfigured) {
          expect(uploaded.toSet(), {
            SharedDbService.hashUrl(channels[0].url),
            SharedDbService.hashUrl(channels[2].url),
          });
        }
      }, sharing: true);
    });

    test('refresh retains partial health and saves fresh metadata', () async {
      final sixthStarted = Completer<void>();
      final pending = Completer<bool>();
      final repository = _ScanRepository((url) async {
        if (url.endsWith('/5')) {
          sixthStarted.complete();
          return pending.future;
        }
        return !url.endsWith('/0');
      });
      final channels = List.generate(6, (index) => Channel(
        name: 'Channel $index', url: 'https://example.test/$index',
        category: 'News', country: 'US',
      ));
      repository.fetched = [
        Channel(name: 'Outside scan', url: 'https://example.test/new'),
        for (final channel in channels.reversed)
          Channel(name: channel.name, url: channel.url, category: 'Music', country: 'US'),
      ];
      await _withScanProvider(repository, channels, (provider, _) async {
        final scan = provider.validateChannels();
        await sixthStarted.future;
        expect(provider.scanProgress, 5);
        await provider.fetchChannels();
        final failed = provider.allChannels.singleWhere((c) => c.name == 'Channel 0');
        expect(failed.isWorking, isFalse);
        expect(failed.lastChecked, isNotNull);
        expect(failed.category, 'Music');
        pending.complete(false);
        await scan;
        expect(provider.scanProgress, 6);
        expect(repository.calls, hasLength(6));
        final saved = repository.cached.last.singleWhere((c) => c.name == 'Channel 0');
        expect(saved.isWorking, isFalse);
        expect(saved.category, 'Music');
        final prefs = await SharedPreferences.getInstance();
        final health = jsonDecode(prefs.getString('channel_health_cache')!) as Map;
        expect(health[SharedDbService.hashUrl(saved.url)]['status'], 'failed');
        expect(provider.allChannels.first.lastChecked, isNull);
      });
    });

    test('alternate results follow stream identity after catalog reordering', () async {
      final started = Completer<void>();
      final pending = Completer<bool>();
      const primary = 'https://example.test/primary';
      const alternate = 'https://example.test/alternate';
      final repository = _ScanRepository((url) async {
        if (url == primary) {
          started.complete();
          return pending.future;
        }
        return true;
      });
      repository.fetched = [
        Channel(name: 'Outside', url: 'https://example.test/outside'),
        Channel(name: 'Multiple sources', urls: [alternate, primary],
            country: 'France', category: 'Music'),
      ];
      await _withScanProvider(repository, [
        Channel(name: 'Multiple sources', urls: [primary, alternate], country: 'US'),
      ], (provider, _) async {
        final scan = provider.validateChannels();
        await started.future;
        await provider.fetchChannels();
        pending.complete(false);
        await scan;
        final channel = provider.allChannels.singleWhere((c) => c.name == 'Multiple sources');
        expect(repository.calls, [primary, alternate]);
        expect(channel.url, alternate);
        expect(channel.isWorking, isTrue);
        expect(channel.country, 'France');
        expect(channel.category, 'Music');
        expect(provider.workingCount, 1);
        expect(provider.failedCount, 0);
      });
    });

    test('cancelled checks cannot overwrite a restarted scan', () async {
      final started = Completer<void>();
      final pending = Completer<bool>();
      var first = true;
      final repository = _ScanRepository((url) async {
        if (first) {
          first = false;
          started.complete();
          return pending.future;
        }
        return true;
      });
      await _withScanProvider(repository, [
        Channel(name: 'Restart', url: 'https://example.test/restart'),
      ], (provider, _) async {
        final oldScan = provider.validateChannels();
        await started.future;
        provider.stopValidation();
        await provider.validateChannels();
        pending.complete(false);
        await oldScan;
        expect(provider.allChannels.single.isWorking, isTrue);
        expect(repository.cached.last.single.isWorking, isTrue);
        expect(provider.workingCount, 1);
        expect(provider.scanProgress, 1);
      });
    });

    test('an empty filter does not scan the full catalog', () async {
      final repository = _ScanRepository((url) async => true);
      await _withScanProvider(repository, [
        Channel(name: 'Only US', url: 'https://example.test/a', country: 'US'),
      ], (provider, _) async {
        provider.setCountry('UK');
        await provider.validateChannels();
        expect(repository.calls, isEmpty);
        expect(provider.isScanning, isFalse);
      });
    });

    test('cancellation also invalidates a pending connectivity check', () async {
      final connectivityStarted = Completer<void>();
      final pending = Completer<List<String>>();
      final repository = _ScanRepository((url) async => true);
      await _withScanProvider(repository, [
        Channel(name: 'Cancelled US', url: 'https://example.test/us', country: 'US'),
        Channel(name: 'Current UK', url: 'https://example.test/uk', country: 'UK'),
      ], (provider, _) async {
        var first = true;
        const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(connectivity, (_) async {
          if (first) {
            first = false;
            connectivityStarted.complete();
            return pending.future;
          }
          return ['wifi'];
        });
        provider.setCountry('US');
        final oldScan = provider.validateChannels();
        await connectivityStarted.future;
        provider.stopValidation();
        provider.setCountry('UK');
        await provider.validateChannels();
        pending.complete(['wifi']);
        await oldScan;
        expect(repository.calls, ['https://example.test/uk']);
        expect(provider.scanTotal, 1);
        expect(provider.scanProgress, 1);
        expect(provider.workingCount, 1);
      });
    });

    test('a throwing stream check is recoverable and persists failed health', () async {
      final repository = _ScanRepository((url) async => throw StateError('network failed'));
      await _withScanProvider(repository, [
        Channel(name: 'Unavailable', url: 'https://example.test/fail'),
      ], (provider, _) async {
        await provider.validateChannels();
        expect(provider.isScanning, isFalse);
        expect(provider.failedCount, 1);
        expect(repository.cached.last.single.isWorking, isFalse);
      });
    });

    test('disposal during persistence does not notify a disposed provider', () async {
      final repository = _ScanRepository((url) async => true)
        ..cacheGate = Completer<void>();
      await _withScanProvider(repository, [
        Channel(name: 'Dispose', url: 'https://example.test/dispose'),
      ], (provider, _) async {
        final scan = provider.validateChannels();
        await repository.cacheStarted.future;
        provider.dispose();
        repository.cacheGate!.complete();
        await scan;
        expect(provider.isScanning, isFalse);
      }, disposeAtEnd: false);
    });
  });

  group('ChannelProvider Tests', () {
    late ChannelProvider provider;
    late List<Channel> sampleChannels;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService.instance.initialize();

      provider = ChannelProvider();
      
      // Create sample channels for testing
      sampleChannels = [
        Channel(
          name: 'CNN International',
          url: 'http://example.com/cnn.m3u8',
          category: 'News',
          country: 'US',
          logo: 'http://example.com/cnn.png',
          language: 'English',
          mediaType: 'TV',
          resolution: '720p',
          bitrate: 2500000,
          isWorking: true,
        ),
        Channel(
          name: 'BBC World News',
          url: 'http://example.com/bbc.m3u8',
          category: 'News',
          country: 'UK',
          logo: 'http://example.com/bbc.png',
          language: 'English',
          mediaType: 'TV',
          resolution: '1080p',
          bitrate: 3500000,
          isWorking: true,
        ),
        Channel(
          name: 'ESPN Sports',
          url: 'http://example.com/espn.m3u8',
          category: 'Sports',
          country: 'US',
          logo: 'http://example.com/espn.png',
          language: 'English',
          mediaType: 'TV',
          resolution: '720p',
          bitrate: 2000000,
          isWorking: true,
        ),
        Channel(
          name: 'BBC Radio 1',
          url: 'http://example.com/radio1.mp3',
          category: 'Radio',
          country: 'UK',
          logo: 'http://example.com/radio1.png',
          language: 'English',
          mediaType: 'Radio',
          resolution: '',
          bitrate: 128000,
          isWorking: true,
        ),
        Channel(
          name: 'France 24',
          url: 'http://example.com/france24.m3u8',
          category: 'News',
          country: 'FR',
          logo: 'http://example.com/france24.png',
          language: 'French',
          mediaType: 'TV',
          resolution: '720p',
          bitrate: 2500000,
          isWorking: false,
        ),
      ];

      // Manually set channels (bypassing network calls for testing)
      provider.setChannelsForTesting(sampleChannels);
    });

    group('Media Type Filtering', () {
      test('FC-2.1: Default "All" filter shows both TV and Radio', () {
        final filtered = provider.channels;
        
        expect(filtered.length, 5);
        expect(filtered.where((ch) => ch.mediaType == 'TV').length, 4);
        expect(filtered.where((ch) => ch.mediaType == 'Radio').length, 1);
      });

      test('FC-2.2: Filter TV channels only', () {
        provider.setMediaType('TV');
        final filtered = provider.channels;
        
        expect(filtered.length, 4);
        expect(filtered.every((ch) => ch.mediaType == 'TV'), true);
      });

      test('FC-2.3: Filter Radio channels only', () {
        provider.setMediaType('Radio');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered.every((ch) => ch.mediaType == 'Radio'), true);
        expect(filtered[0].name, 'BBC Radio 1');
      });

      test('FC-2.4: Toggle back to All from TV', () {
        provider.setMediaType('TV');
        expect(provider.channels.length, 4);
        
        provider.setMediaType('All');
        expect(provider.channels.length, 5);
      });
    });

    group('Category Filtering', () {
      test('FC-3.2: Default "All" shows all channels', () {
        final filtered = provider.channels;
        expect(filtered.length, 5);
      });

      test('FC-3.3: Select specific category "News"', () {
        provider.setCategory('News');
        final filtered = provider.channels;
        
        expect(filtered.length, 3);
        expect(filtered.every((ch) => ch.category == 'News'), true);
      });

      test('FC-3.3: Select specific category "Sports"', () {
        provider.setCategory('Sports');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered[0].name, 'ESPN Sports');
      });

      test('FC-3.5: Reset category filter', () {
        provider.setCategory('News');
        expect(provider.channels.length, 3);
        
        provider.setCategory('All');
        expect(provider.channels.length, 5);
      });

      test('FC-3.1: Categories list populated correctly', () {
        final categories = provider.categories;
        
        expect(categories.contains('News'), true);
        expect(categories.contains('Sports'), true);
        expect(categories.contains('Radio'), true);
        // Provider always prepends 'All' as the first option, so 3 unique
        // source categories produce a list of length 4.
        expect(categories.contains('All'), true);
        expect(categories.length, 4);
      });

      test('EC-2.1: Category with zero results', () {
        provider.setCategory('NonExistentCategory');
        final filtered = provider.channels;
        
        expect(filtered.isEmpty, true);
      });
    });

    group('Country Filtering', () {
      test('FC-4.2: Default "All" shows all channels', () {
        final filtered = provider.channels;
        expect(filtered.length, 5);
      });

      test('FC-4.3: Select specific country "US"', () {
        provider.setCountry('US');
        final filtered = provider.channels;
        
        expect(filtered.length, 2);
        expect(filtered.every((ch) => ch.country == 'US'), true);
      });

      test('FC-4.3: Select specific country "UK"', () {
        provider.setCountry('UK');
        final filtered = provider.channels;
        
        expect(filtered.length, 2);
        expect(filtered.every((ch) => ch.country == 'UK'), true);
      });

      test('FC-4.5: Reset country filter', () {
        provider.setCountry('US');
        expect(provider.channels.length, 2);
        
        provider.setCountry('All');
        expect(provider.channels.length, 5);
      });

      test('FC-4.1: Countries list populated correctly', () {
        final countries = provider.countries;
        
        expect(countries.contains('US'), true);
        expect(countries.contains('UK'), true);
        expect(countries.contains('FR'), true);
        // Provider always prepends 'All' as the first option, so 3 unique
        // source countries produce a list of length 4.
        expect(countries.contains('All'), true);
        expect(countries.length, 4);
      });

      test('FC-4.4: Countries sorted alphabetically', () {
        final countries = provider.countries;
        final sorted = List<String>.from(countries)..sort();
        
        expect(countries, equals(sorted));
      });
    });

    group('Search Functionality', () {
      test('FC-5.2: Search by channel name', () {
        provider.setSearchQuery('CNN');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered[0].name, 'CNN International');
      });

      test('FC-5.3: Case-insensitive search', () {
        provider.setSearchQuery('cnn');
        expect(provider.channels.length, 1);
        
        provider.setSearchQuery('CNN');
        expect(provider.channels.length, 1);
        
        provider.setSearchQuery('CnN');
        expect(provider.channels.length, 1);
      });

      test('FC-5.7: Partial match search', () {
        provider.setSearchQuery('BBC');
        final filtered = provider.channels;
        
        // Should match both "BBC World News" and "BBC Radio 1"
        expect(filtered.length, 2);
        expect(filtered.every((ch) => ch.name.contains('BBC')), true);
      });

      test('FC-5.5: Clear search', () {
        provider.setSearchQuery('CNN');
        expect(provider.channels.length, 1);
        
        provider.setSearchQuery('');
        expect(provider.channels.length, 5);
      });

      test('FC-5.6: Search with no results', () {
        provider.setSearchQuery('XYZ123NotFound');
        final filtered = provider.channels;
        
        expect(filtered.isEmpty, true);
      });

      test('EC-2.2: Search with only spaces', () {
        provider.setSearchQuery('   ');
        final filtered = provider.channels;
        
        // Should either show all or none based on trim logic
        expect(filtered.length, anyOf(0, 5));
      });

      test('EC-2.3: Search with special characters', () {
        provider.setSearchQuery(r'!@#$%');
        final filtered = provider.channels;
        
        // Should not crash, returns no matches
        expect(filtered.isEmpty, true);
      });
    });

    group('Sorting', () {
      test('Smart sort prioritizes working channels by popularity', () {
        final rankedChannels = [
          Channel(
            name: 'Unchecked One',
            url: 'http://example.com/unchecked.m3u8',
            category: 'News',
            country: 'US',
            mediaType: 'TV',
          ),
          Channel(
            name: 'Reliable Low',
            url: 'http://example.com/reliable-low.m3u8',
            category: 'News',
            country: 'US',
            mediaType: 'TV',
            isWorking: true,
            lastChecked: DateTime(2026, 1, 1),
          ),
          Channel(
            name: 'Reliable High',
            url: 'http://example.com/reliable-high.m3u8',
            category: 'News',
            country: 'US',
            mediaType: 'TV',
            isWorking: true,
            lastChecked: DateTime(2026, 1, 1),
          ),
          Channel(
            name: 'Broken One',
            url: 'http://example.com/broken.m3u8',
            category: 'News',
            country: 'US',
            mediaType: 'TV',
            isWorking: false,
            lastChecked: DateTime(2026, 1, 1),
          ),
        ];

        provider.setChannelsForTesting(rankedChannels);
        provider.setChannelPlayCountsForTesting({
          SharedDbService.hashUrl('http://example.com/reliable-high.m3u8'): 20,
          SharedDbService.hashUrl('http://example.com/reliable-low.m3u8'): 5,
        });

        expect(
          provider.channels.map((ch) => ch.name).toList(),
          equals(['Reliable High', 'Reliable Low', 'Broken One', 'Unchecked One']),
        );
      });

      test('Recently added sort reverses source order', () {
        provider.setSortField(SortField.recent);
        provider.setSortDirection(true);

        expect(
          provider.channels.map((ch) => ch.name).toList(),
          equals([
            'France 24',
            'BBC Radio 1',
            'ESPN Sports',
            'BBC World News',
            'CNN International',
          ]),
        );
      });
    });

    group('Combined Filters', () {
      test('FC-6.1: Media type + Category', () {
        provider.setMediaType('TV');
        provider.setCategory('News');
        final filtered = provider.channels;
        
        expect(filtered.length, 3);
        expect(filtered.every((ch) => ch.mediaType == 'TV' && ch.category == 'News'), true);
      });

      test('FC-6.2: Media type + Country', () {
        provider.setMediaType('Radio');
        provider.setCountry('UK');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered[0].name, 'BBC Radio 1');
      });

      test('FC-6.3: Category + Country', () {
        provider.setCategory('News');
        provider.setCountry('US');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered[0].name, 'CNN International');
      });

      test('FC-6.4: All three filters', () {
        provider.setMediaType('TV');
        provider.setCategory('News');
        provider.setCountry('US');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered[0].name, 'CNN International');
      });

      test('FC-6.5: Filters + Search', () {
        provider.setMediaType('TV');
        provider.setCategory('News');
        provider.setSearchQuery('BBC');
        final filtered = provider.channels;
        
        expect(filtered.length, 1);
        expect(filtered[0].name, 'BBC World News');
      });

      test('FC-6.6: Clear all filters', () {
        // Apply all filters
        provider.setMediaType('TV');
        provider.setCategory('News');
        provider.setCountry('US');
        provider.setSearchQuery('CNN');
        expect(provider.channels.length, 1);
        
        // Clear all
        provider.setMediaType('All');
        provider.setCategory('All');
        provider.setCountry('All');
        provider.setSearchQuery('');
        expect(provider.channels.length, 5);
      });

      test('EC-2.1: Combined filters with zero results', () {
        provider.setMediaType('Radio');
        provider.setCategory('Sports');
        final filtered = provider.channels;
        
        expect(filtered.isEmpty, true);
      });
    });

    group('Validation State', () {
      test('FC-11.1: Initial scan progress state', () {
        expect(provider.isScanning, false);
        expect(provider.scanProgress, 0);
        expect(provider.scanTotal, 0);
      });

      test('FC-11.2: Scan progress updates', () {
        // Simulate scan progress
        provider.updateScanProgress(10, 100, 8, 2);
        
        expect(provider.scanProgress, 10);
        expect(provider.scanTotal, 100);
        expect(provider.workingCount, 8);
        expect(provider.failedCount, 2);
      });

      test('FC-11.6: Update channel working status', () {
        final channel = sampleChannels[4]; // France 24 (initially not working)
        expect(channel.isWorking, false);
        
        // Update status
        provider.updateChannelStatus(channel.url, true);
        
        final updated = provider.channels.firstWhere((ch) => ch.url == channel.url);
        expect(updated.isWorking, true);
      });
    });

    group('Loading State', () {
      test('Initial loading state', () {
        final freshProvider = ChannelProvider();
        expect(freshProvider.isLoading, false);
      });

      test('Loading state during fetch', () async {
        final freshProvider = ChannelProvider();
        
        // Start loading
        final future = freshProvider.fetchChannels();
        expect(freshProvider.isLoading, true);
        
        // Wait for completion
        await future;
        expect(freshProvider.isLoading, false);
      });
    });

    group('Edge Cases', () {
      test('EC-2.5: Rapid filter changes', () {
        // Rapidly change filters
        for (int i = 0; i < 100; i++) {
          provider.setMediaType(i % 2 == 0 ? 'TV' : 'Radio');
          provider.setCategory(i % 3 == 0 ? 'News' : 'Sports');
          provider.setCountry(i % 2 == 0 ? 'US' : 'UK');
        }
        
        // Should complete without throwing. Final filter combination may
        // legitimately produce zero matches; we just assert the list is
        // a real (possibly empty) List<Channel>.
        expect(provider.channels, isA<List<Channel>>());
      });

      test('EC-DATA-1: Empty channel list', () {
        provider.setChannelsForTesting([]);
        
        expect(provider.channels.isEmpty, true);
        // categories/countries always include the leading 'All' sentinel,
        // so with no channels they should be exactly ['All'].
        expect(provider.categories, ['All']);
        expect(provider.countries, ['All']);
      });

      test('EC-DATA-2: Single channel', () {
        provider.setChannelsForTesting([sampleChannels[0]]);
        
        expect(provider.channels.length, 1);
        expect(provider.channels.length, 1);
      });

      test('EC-1.10: Very large channel list (10000+)', () {
        final largeList = List.generate(10000, (i) => Channel(
          name: 'Channel $i',
          url: 'http://example.com/channel$i.m3u8',
          category: 'Category ${i % 10}',
          country: 'Country ${i % 50}',
          mediaType: i % 2 == 0 ? 'TV' : 'Radio',
        ));
        
        provider.setChannelsForTesting(largeList);
        
        expect(provider.channels.length, 10000);
        
        // Test filtering performance
        final stopwatch = Stopwatch()..start();
        provider.setCategory('Category 5');
        stopwatch.stop();
        
        expect(stopwatch.elapsedMilliseconds, lessThan(200));
        expect(provider.channels.length, 1000);
      });
    });

    group('Performance', () {
      test('PT-1.4: Filter application time < 200ms', () {
        // Create medium dataset (500 channels)
        final mediumList = List.generate(500, (i) => Channel(
          name: 'Channel $i',
          url: 'http://example.com/channel$i.m3u8',
          category: 'Category ${i % 20}',
          country: 'Country ${i % 50}',
          mediaType: i % 2 == 0 ? 'TV' : 'Radio',
        ));
        
        provider.setChannelsForTesting(mediumList);
        
        final stopwatch = Stopwatch()..start();
        provider.setCategory('Category 5');
        provider.setCountry('Country 10');
        provider.setMediaType('TV');
        stopwatch.stop();
        
        expect(stopwatch.elapsedMilliseconds, lessThan(200));
      });

      test('PT-1.5: Search performance < 100ms per keystroke', () {
        final largeList = List.generate(5000, (i) => Channel(
          name: 'Channel $i',
          url: 'http://example.com/channel$i.m3u8',
          category: 'Category ${i % 20}',
        ));
        
        provider.setChannelsForTesting(largeList);
        
        final stopwatch = Stopwatch()..start();
        provider.setSearchQuery('Channel 123');
        stopwatch.stop();
        
        expect(stopwatch.elapsedMilliseconds, lessThan(100));
      });
    });
  });
}
