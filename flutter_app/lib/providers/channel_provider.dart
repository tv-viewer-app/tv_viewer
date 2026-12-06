import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../repositories/channel_repository.dart';
import '../services/analytics_service.dart';
import '../services/m3u_service.dart';
import '../services/favorites_service.dart';
import '../services/filters_service.dart';
import '../services/parental_controls_service.dart';
import '../services/shared_db_service.dart';
import '../services/epg_service.dart';
import '../models/epg_info.dart';
import '../utils/logger_service.dart';
import '../utils/prefs_lock.dart';

/// #145: Sort field options for channel list.
enum SortField { smart, name, recent, status, category, country }

/// #144: Parsed advanced search query.
class _ParsedQuery {
  final String nameQuery;
  final String? countryFilter;
  final String? categoryFilter;
  final String? languageFilter;
  final String? mediaTypeFilter;
  final String? statusFilter;

  const _ParsedQuery({
    required this.nameQuery,
    this.countryFilter,
    this.categoryFilter,
    this.languageFilter,
    this.mediaTypeFilter,
    this.statusFilter,
  });
}

/// Provider for managing channel state
class ChannelProvider extends ChangeNotifier {
  /// Channel repository resolved from DI container.
  /// Null if get_it hasn't been set up; methods fall back to direct service calls.
  final ChannelRepository? _channelRepo;

  ChannelProvider()
      : _channelRepo = _resolveChannelRepository();

  /// Safely resolve ChannelRepository from get_it.
  /// Returns null if not registered — callers fall back to direct service usage.
  static ChannelRepository? _resolveChannelRepository() {
    try {
      if (GetIt.instance.isRegistered<ChannelRepository>()) {
        return GetIt.instance<ChannelRepository>();
      }
    } catch (_) {
      // get_it not set up yet — fall back to direct service construction
    }
    return null;
  }

  // ── EPG Service ────────────────────────────────────────────────────
  final EpgService _epgService = EpgService();

  /// Get EPG data for a channel by name.
  ChannelEpg? getEpgForChannel(String channelName) {
    return _epgService.getEpgForChannel(channelName);
  }

  /// Get the currently airing program for a channel.
  EpgInfo? getCurrentProgram(String channelName) {
    return _epgService.getCurrentProgram(channelName);
  }

  /// Get the next scheduled program for a channel.
  EpgInfo? getNextProgram(String channelName) {
    return _epgService.getNextProgram(channelName);
  }

  /// Whether EPG data exists for a channel.
  bool hasEpgData(String channelName) {
    return _epgService.hasEpgData(channelName);
  }

  // ISO/common language code → display name mapping
  static const _langNormalize = {
    'heb': 'Hebrew', 'he': 'Hebrew', 'hebrew': 'Hebrew',
    'eng': 'English', 'en': 'English', 'english': 'English',
    'ara': 'Arabic', 'ar': 'Arabic', 'arabic': 'Arabic',
    'spa': 'Spanish', 'es': 'Spanish', 'spanish': 'Spanish',
    'fra': 'French', 'fr': 'French', 'french': 'French',
    'deu': 'German', 'de': 'German', 'german': 'German',
    'ita': 'Italian', 'it': 'Italian', 'italian': 'Italian',
    'por': 'Portuguese', 'pt': 'Portuguese', 'portuguese': 'Portuguese',
    'rus': 'Russian', 'ru': 'Russian', 'russian': 'Russian',
    'tur': 'Turkish', 'tr': 'Turkish', 'turkish': 'Turkish',
    'pol': 'Polish', 'pl': 'Polish', 'polish': 'Polish',
    'zho': 'Chinese', 'zh': 'Chinese', 'chinese': 'Chinese',
    'jpn': 'Japanese', 'ja': 'Japanese', 'japanese': 'Japanese',
    'kor': 'Korean', 'ko': 'Korean', 'korean': 'Korean',
    'hin': 'Hindi', 'hi': 'Hindi', 'hindi': 'Hindi',
    'nld': 'Dutch', 'nl': 'Dutch', 'dutch': 'Dutch',
    'ell': 'Greek', 'el': 'Greek', 'greek': 'Greek',
    'tha': 'Thai', 'th': 'Thai', 'thai': 'Thai',
    'vie': 'Vietnamese', 'vi': 'Vietnamese', 'vietnamese': 'Vietnamese',
    'ind': 'Indonesian', 'id': 'Indonesian', 'indonesian': 'Indonesian',
    'msa': 'Malay', 'ms': 'Malay', 'malay': 'Malay',
    'fil': 'Filipino', 'tl': 'Filipino', 'filipino': 'Filipino',
    'fas': 'Persian', 'fa': 'Persian', 'persian': 'Persian', 'farsi': 'Persian',
    'urd': 'Urdu', 'ur': 'Urdu', 'urdu': 'Urdu',
    'swe': 'Swedish', 'sv': 'Swedish', 'swedish': 'Swedish',
    'nor': 'Norwegian', 'no': 'Norwegian', 'norwegian': 'Norwegian',
    'dan': 'Danish', 'da': 'Danish', 'danish': 'Danish',
    'fin': 'Finnish', 'fi': 'Finnish', 'finnish': 'Finnish',
    'ron': 'Romanian', 'ro': 'Romanian', 'romanian': 'Romanian',
    'hun': 'Hungarian', 'hu': 'Hungarian', 'hungarian': 'Hungarian',
    'ces': 'Czech', 'cs': 'Czech', 'czech': 'Czech',
    'slk': 'Slovak', 'sk': 'Slovak', 'slovak': 'Slovak',
    'bul': 'Bulgarian', 'bg': 'Bulgarian', 'bulgarian': 'Bulgarian',
    'ukr': 'Ukrainian', 'uk': 'Ukrainian', 'ukrainian': 'Ukrainian',
    'srp': 'Serbian', 'sr': 'Serbian', 'serbian': 'Serbian',
    'hrv': 'Croatian', 'hr': 'Croatian', 'croatian': 'Croatian',
    'cat': 'Catalan', 'ca': 'Catalan', 'catalan': 'Catalan',
    'tam': 'Tamil', 'ta': 'Tamil', 'tamil': 'Tamil',
    'tel': 'Telugu', 'te': 'Telugu', 'telugu': 'Telugu',
    'ben': 'Bengali', 'bn': 'Bengali', 'bengali': 'Bengali', 'bangla': 'Bengali',
    'pan': 'Punjabi', 'pa': 'Punjabi', 'punjabi': 'Punjabi',
    'guj': 'Gujarati', 'gu': 'Gujarati', 'gujarati': 'Gujarati',
    'mar': 'Marathi', 'mr': 'Marathi', 'marathi': 'Marathi',
    'mal': 'Malayalam', 'ml': 'Malayalam', 'malayalam': 'Malayalam',
    'kan': 'Kannada', 'kn': 'Kannada', 'kannada': 'Kannada',
    'pus': 'Pashto', 'ps': 'Pashto', 'pashto': 'Pashto',
    'kur': 'Kurdish', 'ku': 'Kurdish', 'kurdish': 'Kurdish',
    'som': 'Somali', 'so': 'Somali', 'somali': 'Somali',
    'amh': 'Amharic', 'am': 'Amharic', 'amharic': 'Amharic',
  };

  static String _normalizeLanguage(String raw) {
    final key = raw.toLowerCase().trim();
    if (key.contains(';')) return _normalizeLanguage(raw.split(';').first);
    return _langNormalize[key] ?? (raw[0].toUpperCase() + raw.substring(1).toLowerCase());
  }

  /// Infer language from country when tvg-language is missing.
  static const _countryToLang = {
    'Israel': 'Hebrew', 'United States': 'English', 'United Kingdom': 'English',
    'USA': 'English', 'UK': 'English', 'Canada': 'English', 'Australia': 'English',
    'Spain': 'Spanish', 'Mexico': 'Spanish', 'Argentina': 'Spanish',
    'Colombia': 'Spanish', 'Chile': 'Spanish', 'Peru': 'Spanish',
    'France': 'French', 'Belgium': 'French', 'Germany': 'German',
    'Austria': 'German', 'Switzerland': 'German', 'Italy': 'Italian',
    'Portugal': 'Portuguese', 'Brazil': 'Portuguese',
    'Russia': 'Russian', 'Turkey': 'Turkish', 'Poland': 'Polish',
    'China': 'Chinese', 'Japan': 'Japanese', 'South Korea': 'Korean',
    'Korea': 'Korean', 'India': 'Hindi', 'Netherlands': 'Dutch',
    'Greece': 'Greek', 'Thailand': 'Thai', 'Vietnam': 'Vietnamese',
    'Indonesia': 'Indonesian', 'Malaysia': 'Malay', 'Philippines': 'Filipino',
    'Iran': 'Persian', 'Pakistan': 'Urdu', 'Sweden': 'Swedish',
    'Norway': 'Norwegian', 'Denmark': 'Danish', 'Finland': 'Finnish',
    'Romania': 'Romanian', 'Hungary': 'Hungarian', 'Czech Republic': 'Czech',
    'Czechia': 'Czech', 'Slovakia': 'Slovak', 'Bulgaria': 'Bulgarian',
    'Ukraine': 'Ukrainian', 'Serbia': 'Serbian', 'Croatia': 'Croatian',
    'Egypt': 'Arabic', 'Saudi Arabia': 'Arabic', 'UAE': 'Arabic',
    'Iraq': 'Arabic', 'Jordan': 'Arabic', 'Lebanon': 'Arabic',
    'Morocco': 'Arabic', 'Tunisia': 'Arabic', 'Algeria': 'Arabic',
    'Libya': 'Arabic', 'Syria': 'Arabic', 'Kuwait': 'Arabic',
    'Qatar': 'Arabic', 'Bahrain': 'Arabic', 'Oman': 'Arabic',
    'Yemen': 'Arabic', 'Palestine': 'Arabic', 'Sudan': 'Arabic',
    'Afghanistan': 'Pashto', 'Somalia': 'Somali', 'Ethiopia': 'Amharic',
    'Cuba': 'Spanish', 'Venezuela': 'Spanish', 'Ecuador': 'Spanish',
    'Dominican Republic': 'Spanish', 'Guatemala': 'Spanish',
    'Ireland': 'English', 'New Zealand': 'English', 'South Africa': 'English',
    'Nigeria': 'English', 'Kenya': 'English', 'Ghana': 'English',
    'Jamaica': 'English', 'Singapore': 'English',
    'Taiwan': 'Chinese', 'Hong Kong': 'Chinese',
    'Bangladesh': 'Bengali', 'Sri Lanka': 'Tamil',
    'Albania': 'Albanian', 'Armenia': 'Armenian', 'Georgia': 'Georgian',
    'Azerbaijan': 'Azerbaijani', 'Kazakhstan': 'Kazakh',
    'Uzbekistan': 'Uzbek', 'Mongolia': 'Mongolian',
    'Nepal': 'Nepali', 'Myanmar': 'Burmese', 'Cambodia': 'Khmer',
    'Laos': 'Lao',
  };

  /// Get effective language for a channel (tvg-language or inferred from country).
  static String _effectiveLanguage(Channel c) {
    final raw = c.language;
    if (raw != null && raw.isNotEmpty && raw != 'Unknown') {
      return _normalizeLanguage(raw);
    }
    final country = c.country;
    if (country != null && _countryToLang.containsKey(country)) {
      return _countryToLang[country]!;
    }
    return 'Unknown';
  }

  List<Channel> _channels = [];
  List<Channel> _filteredChannels = [];
  Set<String> _categories = {};
  Set<String> _countries = {};
  Set<String> _languages = {}; // BL-017: Language filter
  Set<String> _favoriteUrls = {}; // Track favorite channel URLs
  String _selectedCategory = 'All';
  String _selectedCountry = 'All';
  String _selectedLanguage = 'All'; // BL-017: Language filter
  String _selectedMediaType = 'All'; // 'All', 'TV', or 'Radio'
  String _selectedStatus = 'All'; // 'All', 'Working', 'Failed', 'Unchecked'
  String _searchQuery = '';
  bool _isLoading = false;
  bool _isScanning = false;
  int _scanGeneration = 0;
  bool _isDisposed = false;
  bool _isOffline = false; // #41: Offline state tracking
  bool _showFavoritesOnly = false; // Dedicated favorites toggle
  bool _showAllChannels = false; // Reliable-first default catalog
  // Adult content visibility is controlled solely by ParentalControlsService.isOver18
  LocalizedMessage? _errorMessage; // #41: User-facing error message
  int _scanProgress = 0;
  int _scanTotal = 0;
  int _workingCount = 0;
  int _failedCount = 0;

  // #145: Sort state
  SortField _sortField = SortField.smart;
  bool _sortAscending = true;
  Map<String, int> _channelPlayCounts = {};
  Map<String, int> _recentChannelOrder = {};

  /// Generation counter to prevent stale fetch results from overwriting
  /// newer state when multiple fetches race (#80).
  int _fetchGeneration = 0;

  // Getters
  List<Channel> get channels => _filteredChannels;
  /// Unfiltered channel list — used by RadioScreen which applies its own filters.
  List<Channel> get allChannels => List.unmodifiable(_channels);
  List<String> get categories => ['All', ..._categories.toList()..sort()];
  List<String> get countries => ['All', ..._countries.toList()..sort()];
  List<String> get languages => ['All', ..._languages.toList()..sort()]; // BL-017
  List<String> get mediaTypes => ['All', 'TV', 'Radio'];
  List<String> get statusOptions => ['All', 'Working', 'Failed', 'Unchecked'];
  String get selectedCategory => _selectedCategory;
  String get selectedCountry => _selectedCountry;
  String get selectedLanguage => _selectedLanguage; // BL-017
  String get selectedMediaType => _selectedMediaType;
  String get selectedStatus => _selectedStatus;
  String get searchQuery => _searchQuery;
  bool get isLoading => _isLoading;
  bool get isScanning => _isScanning;
  bool get isOffline => _isOffline; // #41
  bool get showFavoritesOnly => _showFavoritesOnly;
  bool get showAllChannels => _showAllChannels;
  String get errorMessage => errorMessageFor(englishLocalizations);
  String errorMessageFor(AppLocalizations l10n) => _errorMessage?.call(l10n) ?? ''; // #41
  int get scanProgress => _scanProgress;
  int get scanTotal => _scanTotal;
  int get workingCount => _workingCount;
  int get failedCount => _failedCount;
  int get totalChannels => _channels.length;
  int get favoritesCount => _favoriteUrls.length;

  // #145: Sort getters
  SortField get sortField => _sortField;
  bool get sortAscending => _sortAscending;


  /// Check network connectivity (#41)
  Future<bool> _hasConnectivity() async {
    try {
      final result = await Connectivity().checkConnectivity();
      final online = !result.contains(ConnectivityResult.none);
      if (_isOffline != !online) {
        _isOffline = !online;
        notifyListeners();
      }
      return online;
    } catch (e) {
      logger.error('Connectivity check failed', e);
      return true; // Assume online if check fails
    }
  }

  /// Clear error message
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  /// Load channels from cache or fetch new
  Future<void> loadChannels() async {
    logger.info('Loading channels...');
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    // Load preferences
    await _loadFavorites();
    await _loadPersistedFilters();

    // Try to load from cache first
    final cached = await _loadFromCache();
    if (cached.isNotEmpty) {
      logger.info('Loaded ${cached.length} channels from cache');
      _channels = cached;
      
      // Load LOCAL health cache FIRST (primary source of truth)
      final localHealthCache = await _loadLocalHealthCache();
      logger.info('Loaded LOCAL health cache for ${localHealthCache.length} channels');
      
      // Try to fetch health cache from Supabase (optional, timeout: 5s)
      Map<String, ChannelStatusResult> supabaseHealthCache = {};
      try {
        final sharedDb = SharedDbService();
        if (SharedDbService.isConfigured) {
          logger.info('Fetching Supabase health cache (5s timeout, optional)...');
          supabaseHealthCache = await sharedDb.fetchRecentResults()
              .timeout(const Duration(seconds: 5));
          logger.info('Loaded Supabase health cache for ${supabaseHealthCache.length} channels');
        }
      } catch (e) {
        logger.info('Supabase unavailable (expected, app works without it): $e');
        // No fallback needed - we already have local cache
      }
      
      // Merge health caches: LOCAL takes precedence over Supabase
      final mergedHealthCache = <String, ChannelStatusResult>{};
      
      // Add Supabase data first (lower priority)
      mergedHealthCache.addAll(supabaseHealthCache);
      
      // Overlay local data (higher priority - more recent for this user)
      mergedHealthCache.addAll(localHealthCache);
      
      logger.info('Merged health cache: ${mergedHealthCache.length} total '
          '(${localHealthCache.length} local, ${supabaseHealthCache.length} from Supabase)');
      
      // Apply merged health cache to channels
      if (mergedHealthCache.isNotEmpty) {
        int updated = 0;
        for (int i = 0; i < _channels.length; i++) {
          final urlHash = SharedDbService.hashUrl(_channels[i].url);
          final cached = mergedHealthCache[urlHash];
          if (cached != null) {
            _channels[i] = _channels[i].copyWith(
              isWorking: cached.status,
              lastChecked: cached.lastChecked,
              status: cached.status ? 'working' : 'failed',
            );
            updated++;
          }
        }
        logger.info('Applied health cache to $updated channels (local priority)');
      }
      
      _updateCategories();
      _rebuildRecentChannelOrder();
      _applyFilters();
      _isLoading = false;
      notifyListeners();
      unawaited(_refreshPopularityScores());

      // Load EPG data in the background (non-blocking)
      _loadEpgInBackground();

      // #41: Check connectivity before background fetch
      if (await _hasConnectivity()) {
        _fetchChannelsInBackground();
      } else {
        _errorMessage = (l10n) => l10n.offlineCachedChannels;
        logger.info('Offline: using ${cached.length} cached channels');
        notifyListeners();
      }
    } else {
      // #41: No cache — check connectivity before fetching
      if (await _hasConnectivity()) {
        logger.info('No cached channels found, fetching fresh data');
        await fetchChannels();
      } else {
        _isOffline = true;
        _isLoading = false;
        _errorMessage = (l10n) => l10n.noInternetRetry;
        logger.warning('Offline with no cache — cannot load channels');
        notifyListeners();
      }
    }
  }

  /// Fetch channels from repositories
  List<Channel> _mergeChannelHealth(List<Channel> incoming) {
    final healthByUrl = {
      for (final channel in _channels)
        if (channel.lastChecked != null) channel.url: channel,
    };
    return incoming.map((channel) {
      Channel? previous;
      for (final url in channel.urls) {
        final candidate = healthByUrl[url];
        if (candidate != null &&
            (previous == null || candidate.lastChecked!.isAfter(previous.lastChecked!))) {
          previous = candidate;
        }
      }
      if (previous == null ||
          (channel.lastChecked != null && channel.lastChecked!.isAfter(previous.lastChecked!))) {
        return channel;
      }
      return channel.copyWith(
        isWorking: previous.isWorking,
        status: previous.status,
        lastChecked: previous.lastChecked,
        workingUrlIndex: channel.urls.indexOf(previous.url),
      );
    }).toList();
  }

  void _applyScanUpdate(Channel updated) {
    final index = _channels.indexWhere((channel) =>
        channel.name == updated.name && channel.urls.contains(updated.url));
    if (index == -1) return;
    final current = _channels[index];
    _channels[index] = current.copyWith(
      isWorking: updated.isWorking,
      status: updated.isWorking ? 'working' : 'failed',
      lastChecked: updated.lastChecked,
      workingUrlIndex: current.urls.indexOf(updated.url),
    );
  }

  Future<bool> _checkScanStream(String url) async {
    try {
      return _channelRepo != null
          ? await _channelRepo!.validateChannelStream(url)
          : await M3UService.checkStream(url);
    } catch (e) {
      logger.warning('Stream validation failed: $e');
      return false;
    }
  }

  Future<void> _persistScanProgress() async {
    await _saveToCache();
    await _saveLocalHealthCache();
  }

  Future<void> fetchChannels() async {
    logger.info('Fetching channels from repositories...');
    _isLoading = true;
    _errorMessage = null;
    final gen = ++_fetchGeneration; // #80: capture current generation
    notifyListeners();

    // #41: Check connectivity before network operations
    if (!await _hasConnectivity()) {
      if (gen != _fetchGeneration) return; // #80: stale fetch
      _isLoading = false;
      _errorMessage = (l10n) => l10n.checkNetworkRetry;
      notifyListeners();
      return;
    }

    try {
      List<Channel> channels;
      if (_channelRepo != null) {
        channels = await _channelRepo!.fetchChannels(
          onProgress: (current, total) {
            // Could add progress indicator here
          },
        );
      } else {
        channels = await M3UService.fetchAllChannels(
          onProgress: (current, total) {
            // Could add progress indicator here
          },
          includeAdult: ParentalControlsService.instance.isOver18,
        );
      }

      // #80: Drop result if a newer fetch was started while we were awaiting
      if (gen != _fetchGeneration) {
        logger.debug('fetchChannels gen $gen superseded by $_fetchGeneration — dropping result');
        return;
      }

      logger.info('Successfully fetched ${channels.length} channels');
      _channels = _mergeChannelHealth(channels);
      _isOffline = false;
      _errorMessage = null;
      _updateCategories();
      _rebuildRecentChannelOrder();
      _applyFilters();
      await _saveToCache();
      if (gen != _fetchGeneration) return;
      unawaited(_refreshPopularityScores());

      // Load EPG data in the background (non-blocking)
      _loadEpgInBackground();
    } catch (e, stackTrace) {
      if (gen != _fetchGeneration) return; // #80: stale fetch
      logger.error('Error fetching channels', e, stackTrace);
      _errorMessage = (l10n) => l10n.channelsLoadCached;
      // #41: Fall back to cache on fetch failure
      if (_channels.isEmpty) {
        final cached = await _loadFromCache();
        if (cached.isNotEmpty) {
          _channels = cached;
          _updateCategories();
          _applyFilters();
          _errorMessage = (l10n) => l10n.networkErrorCached;
        } else {
          _errorMessage = (l10n) => l10n.channelsLoadRetry;
        }
      }
    } finally {
      if (gen == _fetchGeneration) { // #80: only update loading state for latest fetch
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  void _fetchChannelsInBackground() async {
    logger.debug('Starting background channel fetch...');
    // #41: Skip background fetch if offline
    if (!await _hasConnectivity()) {
      logger.debug('Skipping background fetch — offline');
      return;
    }
    final gen = ++_fetchGeneration; // #80: capture current generation
    try {
      List<Channel> channels;
      if (_channelRepo != null) {
        channels = await _channelRepo!.fetchChannels();
      } else {
        channels = await M3UService.fetchAllChannels();
      }
      // #80: Drop result if a newer fetch was started while we were awaiting
      if (gen != _fetchGeneration) {
        logger.debug('Background fetch gen $gen superseded by $_fetchGeneration — dropping result');
        return;
      }
      if (channels.length > _channels.length) {
        logger.info('Background fetch found ${channels.length - _channels.length} new channels');
        _channels = _mergeChannelHealth(channels);
        _isOffline = false;
        _errorMessage = null;
        _updateCategories();
        _rebuildRecentChannelOrder();
        _applyFilters();
        notifyListeners();
        unawaited(_refreshPopularityScores());
        // Save cache off the critical path — don't block UI rebuild
        _saveToCacheDeferred();
      } else {
        logger.debug('Background fetch completed, no new channels');
      }
    } catch (e, stackTrace) {
      logger.error('Background fetch error', e, stackTrace);
    }
  }

  /// Load EPG schedule data in the background without blocking the UI.
  void _loadEpgInBackground() async {
    try {
      await _epgService.fetchEpg(_channels);
      if (!_isDisposed) notifyListeners(); // Refresh UI with EPG data
    } catch (e) {
      logger.warning('EPG background load failed: $e');
      // Graceful degradation — EPG is optional
    }
  }

  /// Prioritize channels by status for smart scanning
  /// Order: unchecked > failed > stale (>24h) > recently working
  /// This ensures we scan channels that need it most first
  List<Channel> _prioritizeByStatus(List<Channel> channels) {
    final now = DateTime.now();
    final unchecked = <Channel>[];
    final failed = <Channel>[];
    final stale = <Channel>[];
    final recentlyWorking = <Channel>[];
    
    for (final ch in channels) {
      if (ch.lastChecked == null) {
        // Never tested
        unchecked.add(ch);
      } else if (!ch.isWorking) {
        // Previously failed
        failed.add(ch);
      } else {
        // Previously working - check if stale
        final age = now.difference(ch.lastChecked!);
        if (age.inHours >= 24) {
          stale.add(ch);
        } else {
          recentlyWorking.add(ch);
        }
      }
    }
    
    logger.info(
      'Smart scan priorities: ${unchecked.length} unchecked, '
      '${failed.length} failed, ${stale.length} stale (>24h), '
      '${recentlyWorking.length} recently working'
    );
    
    return [...unchecked, ...failed, ...stale, ...recentlyWorking];
  }

  /// Validate channels (check if streams are working)
  /// Country to prioritize during scanning (set by user interaction)
  String? _priorityCountry;
  
  /// Boost a country to scan first (called when user browses/plays from a country)
  void boostCountry(String country) {
    _priorityCountry = country;
    logger.info('Scan priority boosted for country: $country');
  }
  
  /// Reorder channels for scanning: priority country first, then new, then revalidate
  List<Channel> _prioritizeForScan(List<Channel> channels) {
    if (_priorityCountry == null || _priorityCountry!.isEmpty) {
      return channels;
    }
    
    final priorityChannels = <Channel>[];
    final otherChannels = <Channel>[];
    
    for (final ch in channels) {
      if (ch.country?.toLowerCase() == _priorityCountry?.toLowerCase()) {
        priorityChannels.add(ch);
      } else {
        otherChannels.add(ch);
      }
    }
    
    if (priorityChannels.isNotEmpty) {
      logger.info('Scan priority: ${priorityChannels.length} channels from $_priorityCountry first');
    }
    
    return [...priorityChannels, ...otherChannels];
  }

  /// Reorder each channel's URLs so known-working sources come first
  void _reorderUrlsByHealth(
    List<Channel> channels,
    Map<String, ChannelStatusResult> cache,
  ) {
    if (cache.isEmpty) return;
    int reordered = 0;
    for (int i = 0; i < channels.length; i++) {
      final ch = channels[i];
      if (ch.urls.length <= 1) continue;

      final scored = <MapEntry<int, String>>[];
      for (final url in ch.urls) {
        final hash = SharedDbService.hashUrl(url);
        final cached = cache[hash];
        int score;
        if (cached != null && cached.status) {
          score = 0; // working
        } else if (cached != null && !cached.status) {
          score = 2; // failed
        } else {
          score = 1; // unchecked
        }
        scored.add(MapEntry(score, url));
      }

      scored.sort((a, b) => a.key.compareTo(b.key));
      final newUrls = scored.map((e) => e.value).toList();

      if (newUrls.first != ch.urls.first) {
        channels[i] = ch.copyWith(
          urls: newUrls,
          url: newUrls.first,
          workingUrlIndex: 0,
        );
        reordered++;
      }
    }
    if (reordered > 0) {
      logger.info('Reordered URLs by health for $reordered multi-source channels');
    }
  }

  Future<void> validateChannels() async {
    if (_isScanning || _isDisposed) return;
    final targets = List<Channel>.from(_filteredChannels);
    if (targets.isEmpty) return;
    final generation = ++_scanGeneration;

    // #41: Check connectivity before validation
    final online = await _hasConnectivity();
    if (generation != _scanGeneration || _isDisposed) return;
    if (!online) {
      _errorMessage = (l10n) => l10n.offlineCannotValidate;
      notifyListeners();
      return;
    }

    if (_isScanning || _isDisposed) return;
    bool isActive() => !_isDisposed && _isScanning && generation == _scanGeneration;
    final checkedResults = <String, ChannelResult>{};
    logger.info('Starting channel validation for ${targets.length} filtered channels');
    _isScanning = true;
    _scanProgress = 0;
    _scanTotal = targets.length;
    _workingCount = 0;
    _failedCount = 0;
    notifyListeners();

    // --- SharedDb: Fetch cached results to skip recently-validated channels ---
    final sharedDb = SharedDbService();
    final Set<String> skippedUrls = {};
    Map<String, ChannelStatusResult> sharedDbCache = {};
    try {
      if (SharedDbService.isConfigured) {
        sharedDbCache = await sharedDb.fetchRecentResults();
        if (!isActive()) return;
        if (sharedDbCache.isNotEmpty) {
          for (final channel in targets) {
            if (sharedDb.shouldSkipValidation(channel.url, sharedDbCache)) {
              _applyScanUpdate(channel.copyWith(
                isWorking: true,
                lastChecked: DateTime.now(),
              ));
              skippedUrls.add(channel.url);
              _workingCount++;
              _scanProgress++;
            }
          }
          if (skippedUrls.isNotEmpty) {
            logger.info(
              'SharedDb: Skipped ${skippedUrls.length}/${targets.length} channels '
              'with cached working status',
            );
            _applyFilters();
            notifyListeners();
          }
        }
      }
    } catch (e) {
      logger.warning('SharedDb: Failed to fetch cached results: $e');
      _workingCount = 0;
      _failedCount = 0;
      _scanProgress = 0;
      skippedUrls.clear();
    }
    // Channels that still need validation
    var channelsToValidate = skippedUrls.isNotEmpty
        ? targets.where((c) => !skippedUrls.contains(c.url)).toList()
        : targets;
    
    // Reorder multi-URL channels: put known-working URLs first
    if (sharedDbCache.isNotEmpty) {
      _reorderUrlsByHealth(channelsToValidate, sharedDbCache);
    }
    
    // Apply smart priority ordering: unchecked > failed > stale (>24h) > recently working
    channelsToValidate = _prioritizeByStatus(channelsToValidate);
    
    // Apply user's country priority on top
    channelsToValidate = _prioritizeForScan(channelsToValidate);
    
    // Channels with failed primary URL that have alternatives
    final altQueue = <Channel>[];

    // Phase 1: Smart scan — only check primary URL per channel
    const batchSize = 5;
    const _scanPersistInterval = 50; // Persist scan progress every N channels (#81)
    int _channelsSinceLastPersist = 0;
    for (int i = 0; i < channelsToValidate.length; i += batchSize) {
      if (!isActive()) return;

      final batch = channelsToValidate.skip(i).take(batchSize).toList();
      
      final updatedChannels = <Channel>[];
      int batchWorking = 0;
      int batchFailed = 0;
      
      await Future.wait(
        batch.map((channel) async {
          // Only check primary (working) URL
          final primaryUrl = channel.url; // Uses workingUrlIndex getter
          final isWorking = await _checkScanStream(primaryUrl);
          
          final updated = channel.copyWith(
            isWorking: isWorking,
            lastChecked: DateTime.now(),
          );
          updatedChannels.add(updated);
          checkedResults[primaryUrl] = ChannelResult(
            url: primaryUrl,
            isWorking: isWorking,
            lastChecked: updated.lastChecked!,
          );

          if (isWorking) {
            batchWorking++;
          } else {
            batchFailed++;
            // Queue for alternative URL check if multi-URL
            if (channel.urls.length > 1) {
              altQueue.add(updated);
            }
          }
        }),
      );
      
      if (!isActive()) return;
      for (final updated in updatedChannels) {
        _applyScanUpdate(updated);
      }
      
      _workingCount += batchWorking;
      _failedCount += batchFailed;
      _scanProgress += batch.length;
      _applyFilters();
      notifyListeners();

      // #81: Periodically persist scan progress so app-kill doesn't lose work
      _channelsSinceLastPersist += batch.length;
      if (_channelsSinceLastPersist >= _scanPersistInterval) {
        _channelsSinceLastPersist = 0;
        // Fire-and-forget — don't block scanning on I/O
        _saveToCache().catchError((e) =>
            logger.warning('Periodic scan cache save failed: $e'));
        _saveLocalHealthCache().catchError((e) =>
            logger.warning('Periodic scan health save failed: $e'));
        logger.debug('Periodic scan persist at $_scanProgress/$_scanTotal');
      }

      await Future.delayed(const Duration(milliseconds: 100));
    }
    
    // Phase 2: Check alternative URLs for failed multi-URL channels
    if (altQueue.isNotEmpty && isActive()) {
      logger.info('Checking alternative URLs for ${altQueue.length} channels...');
      int resolved = 0;
      
      for (final channel in altQueue) {
        if (!isActive()) return;
        final urls = channel.urls;
        final primaryIdx = channel.workingUrlIndex.clamp(0, urls.length - 1);
        
        for (int urlIdx = 0; urlIdx < urls.length; urlIdx++) {
          if (urlIdx == primaryIdx) continue;
          
          final altUrl = urls[urlIdx];
          if (altUrl.isEmpty || !altUrl.startsWith('http')) continue;
          
          final isWorking = await _checkScanStream(altUrl);
          if (!isActive()) return;
          final checkedAt = DateTime.now();
          checkedResults[altUrl] = ChannelResult(
            url: altUrl, isWorking: isWorking, lastChecked: checkedAt,
          );
          
          if (isWorking) {
            _applyScanUpdate(channel.copyWith(
              isWorking: true,
              workingUrlIndex: urlIdx,
              lastChecked: checkedAt,
            ));
            _workingCount++;
            _failedCount--;
            resolved++;
            _applyFilters();
            notifyListeners();
            break;
          }
        }
      }
      
      if (resolved > 0) {
        logger.info('Alternative URL check: resolved $resolved/${altQueue.length} channels');
      }
    }

    if (!isActive()) return;
    logger.info('Channel validation completed: $_workingCount working, $_failedCount failed');
    
    // Save to LOCAL cache FIRST (primary source of truth)
    await _persistScanProgress();
    if (!isActive()) return;
    _isScanning = false;
    logger.info('Saved validation results to LOCAL cache');
    
    // THEN upload to Supabase (SECONDARY, optional, fire-and-forget)
    try {
      if (SharedDbService.isConfigured) {
        final uploadResults = checkedResults.values
            .where((result) => result.url.startsWith('http')).toList();
        if (uploadResults.isNotEmpty) {
          // Fire-and-forget (don't await)
          sharedDb.uploadResults(uploadResults).then((_) {
            logger.info('Uploaded validation results to Supabase (optional)');
          }).catchError((e) {
            logger.info('Supabase upload skipped (expected, app works without it): $e');
          });
        }
      }
    } catch (e) {
      logger.info('Supabase upload skipped (expected, app works without it): $e');
    }
    
    notifyListeners();
  }

  /// Stop validation
  void stopValidation() {
    _isScanning = false;
    _scanGeneration++;
    unawaited(_persistScanProgress());
    notifyListeners();
  }

  /// Set category filter
  void setCategory(String category) {
    _selectedCategory = category;
    _applyFilters();
    notifyListeners();
    FiltersService.saveCategory(category);
  }
  
  /// Set country filter
  void setCountry(String country) {
    _selectedCountry = country;
    _applyFilters();
    notifyListeners();
    FiltersService.saveCountry(country);
  }
  
  /// BL-017: Set language filter
  void setLanguage(String language) {
    _selectedLanguage = language;
    _applyFilters();
    notifyListeners();
    FiltersService.saveLanguage(language);
  }
  
  /// Set media type filter (TV/Radio)
  void setMediaType(String mediaType) {
    _selectedMediaType = mediaType;
    _applyFilters();
    notifyListeners();
    FiltersService.saveMediaType(mediaType);
  }

  /// Set channel status filter (Working/Failed/Unchecked)
  void setStatus(String status) {
    _selectedStatus = status;
    _applyFilters();
    notifyListeners();
    FiltersService.saveStatus(status);
  }

  /// Mark a channel as failed (user-reported broken).
  void markChannelFailed(Channel channel) {
    final idx = _channels.indexWhere((c) => c.url == channel.url);
    if (idx >= 0) {
      _channels[idx] = _channels[idx].copyWith(
        status: 'failed',
        isWorking: false,
        lastChecked: DateTime.now(),
      );
      _applyFilters();
      notifyListeners();
      // Report to Supabase (fire-and-forget)
      SharedDbService.reportChannelStatus(
        url: channel.url,
        status: 'failed',
      );
    }
  }

  /// Mark a channel as working after successful playback.
  /// Called by the player when a "broken" channel actually plays fine.
  /// Updates in-memory state + local cache + Supabase.
  void markChannelWorking(String url, {int? workingUrlIndex}) {
    final idx = _channels.indexWhere((c) => c.urls.contains(url));
    if (idx >= 0) {
      if (!_channels[idx].isWorking || _channels[idx].status != 'working') {
        logger.info('Playback verified working: ${_channels[idx].name} (was marked broken)');
      }
      _channels[idx] = _channels[idx].copyWith(
        status: 'working',
        isWorking: true,
        lastChecked: DateTime.now(),
        workingUrlIndex: workingUrlIndex ?? _channels[idx].urls.indexOf(url),
      );
      _applyFilters();
      notifyListeners();
      // Persist to local cache + Supabase
      updateChannelHealth(url: url, isWorking: true);
    }
  }

  /// Toggle favorites-only filter
  void toggleFavoritesFilter() {
    _showFavoritesOnly = !_showFavoritesOnly;
    _applyFilters();
    notifyListeners();
    FiltersService.saveFavoritesOnly(_showFavoritesOnly);
  }

  /// Toggle reliable-first default hiding of stale/broken channels.
  void toggleShowAllChannels() {
    _showAllChannels = !_showAllChannels;
    _applyFilters();
    notifyListeners();
    FiltersService.saveShowAllChannels(_showAllChannels);
  }

  /// Re-fetch channels after parental controls change (e.g. over-18 toggle).
  /// Called when the user changes their age confirmation in Parental Settings.
  Future<void> refreshAfterParentalChange() async {
    await fetchChannels();
  }

  /// Set search query
  void setSearchQuery(String query) {
    _searchQuery = query;
    _applyFilters();
    notifyListeners();
  }

  /// #145: Set sort field
  void setSortField(SortField field) {
    _sortField = field;
    _applyFilters();
    notifyListeners();
  }

  /// #145: Set sort direction
  void setSortDirection(bool ascending) {
    _sortAscending = ascending;
    _applyFilters();
    notifyListeners();
  }

  /// Clear all filters (BL-008)
  void clearFilters() {
    _selectedCategory = 'All';
    _selectedCountry = 'All';
    _selectedLanguage = 'All';
    _selectedMediaType = 'All';
    _selectedStatus = 'All';
    _showFavoritesOnly = false;
    _showAllChannels = false;
    _searchQuery = '';
    _applyFilters();
    notifyListeners();
    FiltersService.clear();
  }

  /// Load the user's last-used filter selections from SharedPreferences.
  /// Called once during [fetchChannels] before any channels are loaded so the
  /// filter state is correct by the time the list renders.
  Future<void> _loadPersistedFilters() async {
    try {
      final s = await FiltersService.load();
      _selectedCategory = s.category;
      _selectedCountry = s.country;
      _selectedLanguage = s.language;
      _selectedMediaType = s.mediaType;
      _selectedStatus = s.status;
      _showFavoritesOnly = s.favoritesOnly;
      _showAllChannels = s.showAllChannels;
    } catch (e) {
      logger.warning('Failed to restore persisted filters', e);
    }
  }

  /// Check if any filters are active (BL-008)
  bool get hasActiveFilters {
    return _selectedCategory != 'All' ||
        _selectedCountry != 'All' ||
        _selectedLanguage != 'All' ||
        _selectedMediaType != 'All' ||
        _selectedStatus != 'All' ||
        _showFavoritesOnly ||
        _showAllChannels ||
        _searchQuery.isNotEmpty;
  }

  /// Known content categories — must match utils/normalize.py CANONICAL_CATEGORIES
  static const _knownCategories = {
    'Documentary', 'Education', 'Entertainment', 'General', 'Kids',
    'Lifestyle', 'Movies', 'Music', 'Nature', 'News', 'Radio',
    'Religious', 'Shopping', 'Sports',
  };

  void _updateCategories() {
    // Separate real content categories from country names in group-title
    final rawCategories = _channels
        .map((c) => c.category ?? 'Other')
        .where((c) => c.isNotEmpty)
        .toSet();

    // Only include known content categories; filter out country names
    _categories = rawCategories.where((cat) {
      return _knownCategories.contains(cat);
    }).toSet();

    // If very few categories matched, fall back to all (some playlists use custom names)
    if (_categories.length < 3 && rawCategories.length > 3) {
      _categories = rawCategories;
    }

    _countries = _channels
        .map((c) => c.country ?? 'Unknown')
        .where((c) => c.isNotEmpty && c != 'Unknown')
        .toSet();
    // BL-017: Extract languages with normalization + country inference
    _languages = _channels
        .map(_effectiveLanguage)
        .where((c) => c.isNotEmpty && c != 'Unknown')
        .toSet();
  }

  /// Category names that indicate adult/NSFW content
  static const _adultCategories = {'Xxx', 'XXX', 'xxx', 'Adult', 'adult', 'NSFW', 'nsfw'};

  void _rebuildRecentChannelOrder() {
    _recentChannelOrder = <String, int>{};
    for (int i = 0; i < _channels.length; i++) {
      _recentChannelOrder[_channels[i].url] = i;
    }
  }

  int _smartStatusScore(Channel channel) {
    final status = channel.status.toLowerCase();
    if (status == 'working' || (channel.isWorking && channel.lastChecked != null)) {
      return 3;
    }
    if (_isBrokenCatalogStatus(channel)) {
      return 0;
    }
    return 1;
  }

  double _reliabilitySortValue(Channel channel) {
    final reliability = channel.reliability;
    if (reliability != null) return reliability;
    if (_isWorkingCatalogStatus(channel)) return 0.55;
    if (_isBrokenCatalogStatus(channel)) return 0.05;
    return 0.4;
  }

  bool hasReliabilityWarning(Channel channel) {
    final failureRate = channel.failureRate;
    return failureRate != null && failureRate > 0.6;
  }

  bool isHighlyUnreliable(Channel channel) {
    final reliability = channel.reliability;
    return reliability != null && reliability < 0.2;
  }

  bool _isBrokenCatalogStatus(Channel channel) {
    final status = channel.status.toLowerCase();
    return status == 'broken' || status == 'failed';
  }

  bool _isWorkingCatalogStatus(Channel channel) {
    final status = channel.status.toLowerCase();
    return status == 'working' || (channel.isWorking && channel.lastChecked != null);
  }

  bool _isUncheckedCatalogStatus(Channel channel) {
    return !_isWorkingCatalogStatus(channel) && !_isBrokenCatalogStatus(channel);
  }

  bool _isHiddenByReliableDefault(Channel channel) {
    if (_showAllChannels) return false;
    if (channel.hasReliabilityData) return false;
    return _isBrokenCatalogStatus(channel) && channel.reportCount >= 5;
  }

  int _channelPlayCount(Channel channel) {
    final urlHash = SharedDbService.hashUrl(channel.url);
    return _channelPlayCounts[urlHash] ?? 0;
  }

  Future<void> _refreshPopularityScores() async {
    if (_isDisposed) return;
    if (!SharedDbService.isConfigured) {
      if (_channelPlayCounts.isNotEmpty) {
        _channelPlayCounts = {};
        _applyFilters();
        notifyListeners();
      }
      return;
    }

    try {
      final counts = await SharedDbService()
          .fetchTopChannelPlayCounts(limit: 200)
          .timeout(const Duration(seconds: 5));
      if (_isDisposed) return;
      _channelPlayCounts = counts;
      _applyFilters();
      notifyListeners();
    } catch (e) {
      logger.info('Channel popularity unavailable (smart sort falls back to health): $e');
    }
  }

  void _applyFilters() {
    final parentalService = ParentalControlsService.instance;

    _filteredChannels = _channels.where((channel) {
      // Adult content filter — controlled solely by the over-18 toggle
      // in Parental Controls. No separate "show adult" toggle.
      final cat = channel.category ?? '';
      final nameLower = channel.name.toLowerCase();
      final isAdult = _adultCategories.contains(cat) ||
          nameLower.contains('xxx') ||
          nameLower.contains('adult') ||
          nameLower.contains('porn') ||
          nameLower.contains('nsfw');

      if (isAdult && !ParentalControlsService.instance.isOver18) {
        return false;
      }

      // Parental controls category filter — hide channels in blocked categories
      if (parentalService.enabled) {
        if (parentalService.isChannelBlocked(category: channel.category)) {
          return false;
        }
      }

      // Favorites toggle (dedicated button)
      if (_showFavoritesOnly) {
        if (!_favoriteUrls.contains(channel.url)) {
          return false;
        }
      }

      if (_isHiddenByReliableDefault(channel)) {
        return false;
      }

      // Category filter
      if (_selectedCategory != 'All') {
        if ((channel.category ?? 'Other') != _selectedCategory) {
          return false;
        }
      }
      
      // Country filter
      if (_selectedCountry != 'All') {
        if ((channel.country ?? 'Unknown') != _selectedCountry) {
          return false;
        }
      }
      
      // BL-017: Language filter (with normalization + country inference)
      if (_selectedLanguage != 'All') {
        final normalizedLang = _effectiveLanguage(channel);
        if (normalizedLang != _selectedLanguage) {
          return false;
        }
      }
      
      // Media type filter
      if (_selectedMediaType != 'All') {
        if (channel.mediaType != _selectedMediaType) {
          return false;
        }
      }

      // Channel status filter
      if (_selectedStatus == 'Working') {
        if (!_isWorkingCatalogStatus(channel)) {
          return false;
        }
      } else if (_selectedStatus == 'Failed') {
        if (!_isBrokenCatalogStatus(channel)) {
          return false;
        }
      } else if (_selectedStatus == 'Unchecked') {
        if (!_isUncheckedCatalogStatus(channel)) {
          return false;
        }
      }

      // #144: Advanced search filter with syntax support
      if (_searchQuery.isNotEmpty) {
        final parsed = _parseSearchQuery(_searchQuery);

        // Apply advanced search filters (AND logic)
        if (parsed.countryFilter != null) {
          final c = (channel.country ?? '').toLowerCase();
          if (!c.contains(parsed.countryFilter!)) return false;
        }
        if (parsed.categoryFilter != null) {
          final c = (channel.category ?? '').toLowerCase();
          if (!c.contains(parsed.categoryFilter!)) return false;
        }
        if (parsed.languageFilter != null) {
          final lang = _effectiveLanguage(channel).toLowerCase();
          if (!lang.contains(parsed.languageFilter!)) return false;
        }
        if (parsed.mediaTypeFilter != null) {
          if (channel.mediaType.toLowerCase() != parsed.mediaTypeFilter!) return false;
        }
        if (parsed.statusFilter != null) {
          final status = parsed.statusFilter!;
          if (status == 'working' && !_isWorkingCatalogStatus(channel)) return false;
          if (status == 'failed' && !_isBrokenCatalogStatus(channel)) return false;
          if (status == 'unchecked' && !_isUncheckedCatalogStatus(channel)) return false;
        }

        // Free-text name search (remaining text after prefix:value extraction)
        if (parsed.nameQuery.isNotEmpty) {
          if (!channel.name.toLowerCase().contains(parsed.nameQuery)) {
            return false;
          }
        }
      }

      return true;
    }).toList();

    if (_sortField == SortField.smart) {
      _filteredChannels.sort((a, b) {
        final aStatus = _smartStatusScore(a);
        final bStatus = _smartStatusScore(b);
        final statusCmp = bStatus.compareTo(aStatus);
        if (statusCmp != 0) return statusCmp;
        final reliabilityCmp =
            _reliabilitySortValue(b).compareTo(_reliabilitySortValue(a));
        if (reliabilityCmp != 0) return reliabilityCmp;
        final playCmp = _channelPlayCount(b).compareTo(_channelPlayCount(a));
        if (playCmp != 0) return playCmp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    } else {
      _filteredChannels.sort((a, b) {
        int cmp;
        switch (_sortField) {
          case SortField.name:
            cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            break;
          case SortField.recent:
            cmp = (_recentChannelOrder[b.url] ?? -1).compareTo(
              _recentChannelOrder[a.url] ?? -1,
            );
            if (cmp == 0) cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            break;
          case SortField.status:
            cmp = _smartStatusScore(b).compareTo(_smartStatusScore(a));
            if (cmp == 0) {
              cmp = _reliabilitySortValue(b).compareTo(_reliabilitySortValue(a));
            }
            if (cmp == 0) cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            break;
          case SortField.category:
            cmp = (a.category ?? 'zzz').toLowerCase().compareTo(
                  (b.category ?? 'zzz').toLowerCase());
            if (cmp == 0) cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            break;
          case SortField.country:
            cmp = (a.country ?? 'zzz').toLowerCase().compareTo(
                  (b.country ?? 'zzz').toLowerCase());
            if (cmp == 0) cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            break;
          case SortField.smart:
            cmp = 0;
            break;
        }
        return _sortAscending ? cmp : -cmp;
      });
    }
  }

  /// #144: Parse search query for advanced syntax like `country:US news`.
  ///
  /// Recognized prefixes: country, category, language, type/media, status.
  /// Remaining text (not matching a prefix) is used as free-text name search.
  static _ParsedQuery _parseSearchQuery(String query) {
    String? countryFilter;
    String? categoryFilter;
    String? languageFilter;
    String? mediaTypeFilter;
    String? statusFilter;
    final remaining = <String>[];

    final parts = query.split(RegExp(r'\s+'));
    for (final part in parts) {
      final colonIdx = part.indexOf(':');
      if (colonIdx > 0 && colonIdx < part.length - 1) {
        final prefix = part.substring(0, colonIdx).toLowerCase();
        final value = part.substring(colonIdx + 1).toLowerCase();
        switch (prefix) {
          case 'country':
            countryFilter = value;
            break;
          case 'category':
          case 'cat':
            categoryFilter = value;
            break;
          case 'language':
          case 'lang':
            languageFilter = value;
            break;
          case 'type':
          case 'media':
            mediaTypeFilter = value;
            break;
          case 'status':
            statusFilter = value;
            break;
          default:
            remaining.add(part);
        }
      } else {
        remaining.add(part);
      }
    }

    return _ParsedQuery(
      nameQuery: remaining.join(' ').toLowerCase().trim(),
      countryFilter: countryFilter,
      categoryFilter: categoryFilter,
      languageFilter: languageFilter,
      mediaTypeFilter: mediaTypeFilter,
      statusFilter: statusFilter,
    );
  }

  Future<List<Channel>> _loadFromCache() async {
    // Use repository if available; otherwise fall back to direct SharedPreferences
    if (_channelRepo != null) {
      try {
        return await _channelRepo!.getCachedChannels();
      } catch (e, stackTrace) {
        logger.error('Error loading cache via repository', e, stackTrace);
        return [];
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = prefs.getString('channels_cache');
      if (json != null) {
        // Decode in background isolate to avoid blocking UI on large caches
        return await compute(_decodeChannelCache, json);
      }
    } catch (e, stackTrace) {
      logger.error('Error loading cache', e, stackTrace);
    }
    return [];
  }

  /// Top-level function for compute() — decodes channel cache JSON in isolate.
  static List<Channel> _decodeChannelCache(String json) {
    final List<dynamic> data = jsonDecode(json);
    return data.map((e) => Channel.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Deferred cache save — runs JSON encoding in a background isolate
  /// so it doesn't block the UI thread after a large channel update.
  void _saveToCacheDeferred() {
    // Fire-and-forget; errors are logged internally
    _saveToCache();
  }

  Future<void> _saveToCache() async {
    // Use repository if available; otherwise fall back to direct SharedPreferences
    if (_channelRepo != null) {
      try {
        await _channelRepo!.cacheChannels(_channels);
        logger.debug('Saved ${_channels.length} channels to cache via repository');
      } catch (e, stackTrace) {
        logger.error('Error saving cache via repository', e, stackTrace);
      }
      return;
    }
    try {
      // Encode JSON in a background isolate to avoid blocking UI
      final channelMaps = _channels.map((c) => c.toJson()).toList();
      final json = await compute(_encodeJsonInBackground, channelMaps);
      final prefs = await SharedPreferences.getInstance();
      await prefs.safeSetString('channels_cache', json);
      logger.debug('Saved ${_channels.length} channels to cache');
    } catch (e, stackTrace) {
      logger.error('Error saving cache', e, stackTrace);
    }
  }

  /// Top-level function for compute() — JSON encodes channel data in isolate.
  static String _encodeJsonInBackground(List<Map<String, dynamic>> data) {
    return jsonEncode(data);
  }

  // ========== Local Health Cache Management ==========
  
  /// Save channel health status to local cache
  /// This acts as a fallback when Supabase is unavailable
  Future<void> _saveLocalHealthCache() async {
    try {
      final healthMap = <String, Map<String, dynamic>>{};
      
      for (final channel in _channels) {
        if (channel.lastChecked != null) {
          final urlHash = SharedDbService.hashUrl(channel.url);
          healthMap[urlHash] = {
            'status': channel.isWorking ? 'working' : 'failed',
            'lastChecked': channel.lastChecked!.toIso8601String(),
            'responseTimeMs': null,
          };
        }
      }
      
      final prefs = await SharedPreferences.getInstance();
      await prefs.safeSetString('channel_health_cache', jsonEncode(healthMap));
      logger.debug('Saved local health cache for ${healthMap.length} channels');
    } catch (e, stackTrace) {
      logger.error('Error saving local health cache', e, stackTrace);
    }
  }
  
  /// Load channel health status from local cache
  /// Returns a map of url_hash -> {status, lastChecked, responseTimeMs}
  Future<Map<String, ChannelStatusResult>> _loadLocalHealthCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = prefs.getString('channel_health_cache');
      if (json != null) {
        final Map<String, dynamic> data = jsonDecode(json);
        final results = <String, ChannelStatusResult>{};
        
        for (final entry in data.entries) {
          final urlHash = entry.key;
          final value = entry.value as Map<String, dynamic>;
          final status = value['status'] as String;
          final lastCheckedStr = value['lastChecked'] as String?;
          final responseTimeMs = value['responseTimeMs'] as int?;
          
          if (lastCheckedStr != null) {
            results[urlHash] = ChannelStatusResult(
              status: status == 'working',
              lastChecked: DateTime.parse(lastCheckedStr),
              responseTimeMs: responseTimeMs,
            );
          }
        }
        
        logger.debug('Loaded local health cache for ${results.length} channels');
        return results;
      }
    } catch (e, stackTrace) {
      logger.error('Error loading local health cache (clearing corrupt data)', e, stackTrace);
      // Clear corrupt cache to prevent repeated failures on every startup
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.safeRemove('channel_health_cache');
      } catch (_) {}
      return {};
    }
    return {};
  }
  
  /// Update a single channel's health status in local cache
  /// This is called when a channel fails during playback (local cache is PRIMARY)
  /// Then the failure is optionally reported to Supabase (fire-and-forget)
  Future<void> updateChannelHealth({
    required String url,
    required bool isWorking,
    int? responseTimeMs,
  }) async {
    try {
      await PrefsLock.instance.guardWrite(() async {
        final prefs = await SharedPreferences.getInstance();
        final json = prefs.getString('channel_health_cache');
        Map<String, dynamic> healthMap = {};

        if (json != null) {
          healthMap = jsonDecode(json) as Map<String, dynamic>;
        }

        final urlHash = SharedDbService.hashUrl(url);
        healthMap[urlHash] = {
          'status': isWorking ? 'working' : 'failed',
          'lastChecked': DateTime.now().toUtc().toIso8601String(),
          'responseTimeMs': responseTimeMs,
        };

        await prefs.setString('channel_health_cache', jsonEncode(healthMap));
      }, operation: 'updateChannelHealth');
      logger.debug('Updated local health cache for channel: $url (working=$isWorking)');
      
      // Fire-and-forget report to Supabase (SECONDARY, optional)
      SharedDbService.reportChannelStatus(
        url: url,
        status: isWorking ? 'working' : 'failed',
        responseTimeMs: responseTimeMs,
      );
    } catch (e, stackTrace) {
      logger.error('Error updating local health cache', e, stackTrace);
    }
  }

  /// Get working channels only
  List<Channel> get workingChannels =>
      _filteredChannels.where((c) => c.isWorking).toList();

  /// Export channels as M3U
  String exportAsM3U() {
    final buffer = StringBuffer();
    buffer.writeln('#EXTM3U');

    for (final channel in workingChannels) {
      // Escape special characters in attribute values
      final groupTitle = (channel.category ?? 'Other')
          .replaceAll('"', "'")
          .replaceAll('\n', ' ');
      final channelName = channel.name
          .replaceAll(',', ' ')
          .replaceAll('\n', ' ');
      buffer.writeln(
          '#EXTINF:-1 group-title="$groupTitle",$channelName');
      buffer.writeln(channel.url);
    }

    return buffer.toString();
  }

  // ========== Favorites Management ==========

  /// Check if a channel is favorited
  bool isFavorite(Channel channel) {
    return _favoriteUrls.contains(channel.url);
  }

  /// Toggle favorite status for a channel
  Future<void> toggleFavorite(Channel channel) async {
    if (_favoriteUrls.contains(channel.url)) {
      _favoriteUrls.remove(channel.url);
      if (_channelRepo != null) {
        await _channelRepo!.removeFavorite(channel.url);
      } else {
        await FavoritesService.removeFavorite(channel.url);
      }
    } else {
      _favoriteUrls.add(channel.url);
      if (_channelRepo != null) {
        await _channelRepo!.addFavorite(channel.url);
      } else {
        await FavoritesService.addFavorite(channel.url);
      }
      AnalyticsService.instance.trackActivationMilestone('first_favorite');
    }
    
    // If currently viewing favorites, reapply filters
    if (_selectedCategory == 'Favorites') {
      _applyFilters();
    }
    
    notifyListeners();
  }

  /// Load favorites from persistent storage
  Future<void> _loadFavorites() async {
    try {
      if (_channelRepo != null) {
        _favoriteUrls = await _channelRepo!.getFavorites();
      } else {
        _favoriteUrls = await FavoritesService.loadFavorites();
      }
    } catch (e, stackTrace) {
      logger.error('Error loading favorites (starting with empty set)', e, stackTrace);
      _favoriteUrls = {};
    }
  }

  /// Get all favorite channels
  List<Channel> get favoriteChannels =>
      _channels.where((c) => _favoriteUrls.contains(c.url)).toList();

  // ── Testing Support ────────────────────────────────────────────────
  
  /// Set channels for testing purposes (bypasses network calls)
  @visibleForTesting
  void setChannelsForTesting(List<Channel> channels) {
    _channels = channels;
    _updateCategories();
    _rebuildRecentChannelOrder();
    _applyFilters();
    notifyListeners();
  }

  @visibleForTesting
  void setChannelPlayCountsForTesting(Map<String, int> playCounts) {
    _channelPlayCounts = Map<String, int>.from(playCounts);
    _applyFilters();
    notifyListeners();
  }
  
  /// Update scan progress for testing
  @visibleForTesting
  void updateScanProgress(int progress, int total, int working, int failed) {
    _scanProgress = progress;
    _scanTotal = total;
    _workingCount = working;
    _failedCount = failed;
    _isScanning = progress < total;
    notifyListeners();
  }
  
  /// Update channel working status for testing
  @visibleForTesting
  void updateChannelStatus(String url, bool isWorking) {
    final index = _channels.indexWhere((ch) => ch.url == url);
    if (index != -1) {
      _channels[index] = _channels[index].copyWith(isWorking: isWorking);
      _applyFilters();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _isScanning = false;
    _scanGeneration++;
    _fetchGeneration++;
    _epgService.dispose();
    super.dispose();
  }
}
