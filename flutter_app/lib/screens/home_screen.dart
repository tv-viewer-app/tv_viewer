import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../l10n/l10n.dart';
import '../config/app_distribution.dart';
import '../providers/channel_provider.dart';
import '../models/channel.dart';
import '../services/feedback_service.dart';
import '../services/onboarding_service.dart';
import '../services/analytics_service.dart';
import '../services/parental_controls_service.dart';
import '../services/watch_history_service.dart';
import '../widgets/channel_tile.dart';
import '../widgets/contribute_channel_dialog.dart';
import '../widgets/filter_dropdown.dart';
import '../widgets/pin_dialog.dart';
import '../widgets/scan_progress_bar.dart';
import '../widgets/onboarding_tooltip.dart';
import '../widgets/consent_dialog.dart';
import '../widgets/safe_channel_logo.dart';
import 'diagnostics_screen.dart';
import 'help_screen.dart';
import 'map_screen.dart';
import 'player_screen.dart';
import 'radio_screen.dart';
import 'settings_screen.dart';
import 'statistics_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  Timer? _searchAnalyticsTimer;
  
  // Keys for onboarding tooltips
  final GlobalKey _scanButtonKey = GlobalKey();
  final GlobalKey _filterAreaKey = GlobalKey();
  
  bool _hasShownOnboarding = false;
  bool _filtersCollapsed = true;
  bool _recentCollapsed = false;
  int _currentTooltipIndex = 0;
  List<String> _tooltipsToShow = [];
  
  // Watch history
  List<Map<String, dynamic>> _recentChannels = [];

  // Tablet embedded player state
  Channel? _tabletSelectedChannel;
  int? _tabletSelectedIndex;

  // True while the embedded PlayerScreen is in fullscreen mode (#206).
  // When true, the home Scaffold hides its AppBar/drawer/channel list and
  // gives 100% of the screen to the player.
  bool _playerFullscreen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeAfterConsent();
    });
  }

  Future<void> _initializeAfterConsent() async {
    final accepted = await _showConsentIfNeeded();
    if (!accepted || !mounted) return;

    await Future.wait([
      context.read<ChannelProvider>().loadChannels(),
      _loadRecentHistory(),
    ]);
    if (!mounted) return;

    _checkRatingPrompt();
    _checkAndShowOnboarding();
  }
  
  /// Show first-launch consent dialog if not yet shown.
  Future<bool> _showConsentIfNeeded() async {
    if (!mounted) return false;
    final needsConsent = await ConsentDialog.needsConsent();
    if (needsConsent && mounted) {
      final accepted = await ConsentDialog.show(context);
      if (!accepted && mounted) {
        Navigator.of(context).maybePop();
        return false;
      }
    }
    return mounted;
  }

  /// BL-032: Check and show rating prompt if needed
  Future<void> _checkRatingPrompt() async {
    final shouldShow = await FeedbackService.shouldShowRatingPrompt();
    if (shouldShow && mounted) {
      // Delay to avoid showing immediately on app launch
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) {
          FeedbackService.showRatingPrompt(context);
        }
      });
    }
  }
  
  /// Load recent watch history for the "Recently Played" section
  Future<void> _loadRecentHistory() async {
    final recent = await WatchHistoryService.getRecent(limit: 5);
    if (mounted) {
      setState(() {
        _recentChannels = recent;
      });
    }
  }
  
  Future<void> _checkAndShowOnboarding() async {
    if (_hasShownOnboarding) return;
    
    _tooltipsToShow = await OnboardingService.getTooltipsToShow();
    if (_tooltipsToShow.isNotEmpty && mounted) {
      _hasShownOnboarding = true;
      // Delay to ensure widgets are rendered
      await Future.delayed(const Duration(milliseconds: 800));
      if (mounted) {
        _showNextTooltip();
      }
    }
  }

  void _showNextTooltip() {
    if (_currentTooltipIndex >= _tooltipsToShow.length) {
      // All tooltips shown, mark onboarding as complete
      OnboardingService.completeOnboarding();
      return;
    }

    final tooltipId = _tooltipsToShow[_currentTooltipIndex];
    GlobalKey? targetKey;
    String message = '';
    ArrowPosition position = ArrowPosition.bottom;

    switch (tooltipId) {
      case 'scan_button':
        targetKey = _scanButtonKey;
        message = context.l10n.scanTooltip;
        position = ArrowPosition.top;
        break;
      case 'filter_area':
        targetKey = _filterAreaKey;
        message = context.l10n.filterTooltip;
        position = ArrowPosition.top;
        break;
      case 'favorite_button':
        // This will be shown on first channel tile (future enhancement)
        _currentTooltipIndex++;
        OnboardingService.markTooltipAsShown(tooltipId);
        _showNextTooltip();
        return;
    }

    if (targetKey != null && mounted) {
      OnboardingOverlay.show(
        context,
        message: message,
        targetKey: targetKey,
        arrowPosition: position,
        onDismiss: () {
          OnboardingService.markTooltipAsShown(tooltipId);
          _currentTooltipIndex++;
          Future.delayed(const Duration(milliseconds: 300), () {
            if (mounted) {
              _showNextTooltip();
            }
          });
        },
      );
    }
  }

  @override
  void dispose() {
    _searchAnalyticsTimer?.cancel();
    _searchController.dispose();
    OnboardingOverlay.dismiss();
    super.dispose();
  }

  void _clearSearch({bool refreshUi = false}) {
    _searchAnalyticsTimer?.cancel();
    _searchController.clear();
    context.read<ChannelProvider>().setSearchQuery('');
    if (refreshUi && mounted) {
      setState(() {});
    }
  }

  void _handleSearchChanged(String value, {bool refreshUi = false}) {
    final provider = context.read<ChannelProvider>();
    provider.setSearchQuery(value);
    if (refreshUi && mounted) {
      setState(() {});
    }

    _searchAnalyticsTimer?.cancel();
    final trimmedQuery = value.trim();
    if (trimmedQuery.isEmpty) {
      return;
    }

    _searchAnalyticsTimer = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      final currentQuery = _searchController.text.trim();
      if (currentQuery.isEmpty) return;

      AnalyticsService.instance.trackEvent('search', {
        'query_length': currentQuery.length,
        'result_count': context.read<ChannelProvider>().channels.length,
        'platform': 'android',
      });
      AnalyticsService.instance.trackActivationMilestone('first_search');
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final screenWidth = mq.size.width;
    // Use shortestSide for the phone-vs-tablet decision — width alone treats
    // every landscape phone as a tablet and breaks the layout (#212).
    final isTablet = mq.size.shortestSide > 600;
    final isLandscape = mq.orientation == Orientation.landscape;
    final compactAppBar = isLandscape && !isTablet;
    return Scaffold(
      backgroundColor: _playerFullscreen ? Colors.black : null,
      appBar: _playerFullscreen
          ? null
          : AppBar(
        toolbarHeight: compactAppBar ? 40 : null,
        titleSpacing: compactAppBar ? 4 : null,
        // In compact mode the title is replaced by an inline search field
        // so the body can give 100% of its vertical space to the channel list.
        title: compactAppBar
            ? _buildAppBarSearch()
            : Text(
                '📺 TV Viewer',
                style: compactAppBar ? const TextStyle(fontSize: 14) : null,
              ),
        actions: [
          // Filter drawer toggle (landscape phone only)
          if (compactAppBar)
            IconButton(
              icon: Consumer<ChannelProvider>(
                builder: (context, provider, _) => Badge(
                  isLabelVisible: provider.hasActiveFilters,
                  child: const Icon(Icons.filter_list, size: 20),
                ),
              ),
              iconSize: 20,
              padding: const EdgeInsets.all(0),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: AppLocalizations.of(context)!.filters,
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            ),
          // Add Channel button
          IconButton(
            icon: const Icon(Icons.add_circle_outline),
            iconSize: compactAppBar ? 20 : null,
            padding: compactAppBar ? const EdgeInsets.all(0) : const EdgeInsets.all(8),
            constraints: compactAppBar ? const BoxConstraints(minWidth: 32, minHeight: 32) : null,
            tooltip: AppLocalizations.of(context)!.contributeChannel,
            onPressed: () => ContributeChannelDialog.show(context),
          ),
          // World Map button
          if (!compactAppBar)
            IconButton(
              icon: const Icon(Icons.map),
              tooltip: AppLocalizations.of(context)!.worldMap,
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MapScreen()),
              ),
            ),
          Consumer<ChannelProvider>(
            builder: (context, provider, _) {
              if (provider.isScanning) {
                return IconButton(
                  key: _scanButtonKey,
                  icon: const Icon(Icons.stop),
                  iconSize: compactAppBar ? 20 : null,
                  padding: compactAppBar ? const EdgeInsets.all(0) : const EdgeInsets.all(8),
                  constraints: compactAppBar ? const BoxConstraints(minWidth: 32, minHeight: 32) : null,
                  tooltip: AppLocalizations.of(context)!.stopScan,
                  onPressed: () => provider.stopValidation(),
                );
              }
              return IconButton(
                key: _scanButtonKey,
                icon: const Icon(Icons.refresh),
                iconSize: compactAppBar ? 20 : null,
                padding: compactAppBar ? const EdgeInsets.all(0) : const EdgeInsets.all(8),
                constraints: compactAppBar ? const BoxConstraints(minWidth: 32, minHeight: 32) : null,
                tooltip: AppLocalizations.of(context)!.scanChannels,
                onPressed: () => provider.validateChannels(),
              );
            },
          ),
          Consumer<ChannelProvider>(
            builder: (context, provider, _) => PopupMenuButton<String>(
              tooltip: AppLocalizations.of(context)!.sortChannels,
              icon: const Icon(Icons.sort),
              iconSize: compactAppBar ? 20 : null,
              padding: compactAppBar ? const EdgeInsets.all(0) : const EdgeInsets.all(8),
              constraints: compactAppBar ? const BoxConstraints(minWidth: 32, minHeight: 32) : null,
              onSelected: (value) {
                if (value == 'smart') {
                  provider.setSortField(SortField.smart);
                  provider.setSortDirection(true);
                } else if (value == 'name_asc') {
                  provider.setSortField(SortField.name);
                  provider.setSortDirection(true);
                } else if (value == 'name_desc') {
                  provider.setSortField(SortField.name);
                  provider.setSortDirection(false);
                } else if (value == 'recent') {
                  provider.setSortField(SortField.recent);
                  provider.setSortDirection(true);
                }
              },
              itemBuilder: (context) => [
                CheckedPopupMenuItem<String>(
                  value: 'smart',
                  checked: provider.sortField == SortField.smart,
                  child: Text(AppLocalizations.of(context)!.sortSmart),
                ),
                CheckedPopupMenuItem<String>(
                  value: 'name_asc',
                  checked: provider.sortField == SortField.name && provider.sortAscending,
                  child: Text(AppLocalizations.of(context)!.sortAscending),
                ),
                CheckedPopupMenuItem<String>(
                  value: 'name_desc',
                  checked: provider.sortField == SortField.name && !provider.sortAscending,
                  child: Text(AppLocalizations.of(context)!.sortDescending),
                ),
                CheckedPopupMenuItem<String>(
                  value: 'recent',
                  checked: provider.sortField == SortField.recent,
                  child: Text(AppLocalizations.of(context)!.recentlyAdded),
                ),
              ],
            ),
          ),
          // Settings gear button
          IconButton(
            icon: const Icon(Icons.settings),
            iconSize: compactAppBar ? 20 : null,
            padding: compactAppBar ? const EdgeInsets.all(0) : const EdgeInsets.all(8),
            constraints: compactAppBar ? const BoxConstraints(minWidth: 32, minHeight: 32) : null,
            tooltip: AppLocalizations.of(context)!.settings,
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'help') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const HelpScreen(),
                  ),
                );
              } else if (value == 'diagnostics') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const DiagnosticsScreen(),
                  ),
                );
              } else if (value == 'statistics') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const StatisticsScreen(),
                  ),
                );
              } else if (value == 'feedback') {
                FeedbackService.showFeedbackDialog(context);
              } else if (value == 'rate') {
                FeedbackService.openAppStore();
              } else if (value == 'about') {
                _showAboutDialog();
              } else if (value == 'radio') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const RadioScreen()),
                );
              } else if (value == 'map') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const MapScreen()),
                );
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'radio',
                child: Row(
                  children: [
                    const Icon(Icons.radio),
                    const SizedBox(width: 8),
                    Text(AppLocalizations.of(context)!.radioPlayer),
                  ],
                ),
              ),
              if (compactAppBar)
                PopupMenuItem(
                  value: 'map',
                  child: Row(
                    children: [
                      const Icon(Icons.map),
                      const SizedBox(width: 8),
                      Text(AppLocalizations.of(context)!.worldMap),
                    ],
                  ),
                ),
              const PopupMenuDivider(),
              // ── Feedback ───────────────────────────────────────────
              PopupMenuItem(
                value: 'feedback',
                child: Row(
                  children: [
                    const Icon(Icons.feedback),
                    const SizedBox(width: 8),
                    Text(AppLocalizations.of(context)!.sendFeedback),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'rate',
                child: Row(
                  children: [
                    const Icon(Icons.star),
                    const SizedBox(width: 8),
                    Text(AppLocalizations.of(context)!.rateApp),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              // ── Help & info ────────────────────────────────────────
              PopupMenuItem(
                value: 'help',
                child: Row(
                  children: [
                    const Icon(Icons.help_outline),
                    const SizedBox(width: 8),
                    Text(AppLocalizations.of(context)!.helpSupport),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'diagnostics',
                child: Row(
                  children: [
                    const Icon(Icons.bug_report),
                    const SizedBox(width: 8),
                    Text(AppLocalizations.of(context)!.diagnostics),
                  ],
                ),
              ),
              if (AppDistribution.allowsSupabase)
                PopupMenuItem(
                  value: 'statistics',
                  child: Row(
                    children: [
                      const Icon(Icons.bar_chart),
                      const SizedBox(width: 8),
                      Text(AppLocalizations.of(context)!.communityStats),
                    ],
                  ),
                ),
              PopupMenuItem(
                value: 'about',
                child: Row(
                  children: [
                    const Icon(Icons.info),
                    const SizedBox(width: 8),
                    Text(AppLocalizations.of(context)!.about),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      // Filter drawer for landscape phone mode
      drawer: (_playerFullscreen || !compactAppBar) ? null : _buildFilterDrawer(),
      key: _scaffoldKey,
      body: isTablet && isLandscape
          ? _buildTabletLandscapeBody()
          : isTablet && !isLandscape
              ? _buildTabletPortraitBody()
              : isLandscape
                  ? _buildLandscapeBody()
                  : _buildPortraitBody(),
    );
  }

  /// Builds the scan progress bar widget.
  Widget _buildScanProgress() {
    return Consumer<ChannelProvider>(
      builder: (context, provider, _) {
        if (provider.isScanning) {
          return ScanProgressBar(
            progress: provider.scanProgress,
            total: provider.scanTotal,
            workingCount: provider.workingCount,
            failedCount: provider.failedCount,
          );
        }
        return const SizedBox.shrink();
      },
    );
  }

  /// Builds the error / offline banner widget.
  Widget _buildErrorBanner() {
    return Consumer<ChannelProvider>(
      builder: (context, provider, _) {
        if (provider.errorMessageFor(context.l10n).isEmpty) {
          return const SizedBox.shrink();
        }
        return MaterialBanner(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          content: Text(provider.errorMessageFor(context.l10n)),
          leading: Icon(
            provider.isOffline ? Icons.wifi_off : Icons.error_outline,
            color: provider.isOffline ? Colors.orange : Colors.red,
          ),
          backgroundColor: provider.isOffline
              ? Colors.orange.withOpacity(0.1)
              : Colors.red.withOpacity(0.1),
          actions: [
            TextButton(
              onPressed: () {
                provider.clearError();
                provider.fetchChannels();
              },
              child: Text(AppLocalizations.of(context)!.retry),
            ),
            TextButton(
              onPressed: () => provider.clearError(),
              child: Text(AppLocalizations.of(context)!.dismiss),
            ),
          ],
        );
      },
    );
  }

  /// Compact inline search field rendered in the AppBar for landscape phones.
  /// Replaces the title + inline search bar to reclaim vertical space (#212).
  Widget _buildAppBarSearch() {
    return SizedBox(
      height: 32,
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.5),
          hintText: AppLocalizations.of(context)!.searchChannelsHint,
          hintStyle: const TextStyle(fontSize: 13),
          prefixIcon: const Icon(Icons.search, size: 18),
          prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear, size: 16),
                  padding: const EdgeInsets.all(0),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () {
                    _clearSearch(refreshUi: true);
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide.none,
          ),
        ),
        onChanged: (v) => _handleSearchChanged(v, refreshUi: true),
      ),
    );
  }

  /// Builds the search bar widget.
  Widget _buildSearchBar({double padding = 12.0}) {
    return Padding(
      padding: EdgeInsets.all(padding),
      child: SearchBar(
        controller: _searchController,
        hintText: AppLocalizations.of(context)!.searchChannelsHint,
        leading: const Padding(
          padding: EdgeInsets.only(left: 8),
          child: Icon(Icons.search),
        ),
        trailing: [
          if (_searchController.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => _clearSearch(),
            ),
        ],
        elevation: MaterialStateProperty.all(0),
        padding: MaterialStateProperty.all(
          const EdgeInsets.symmetric(horizontal: 16),
        ),
        shape: MaterialStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
        ),
        onChanged: (value) => _handleSearchChanged(value),
      ),
    );
  }

  /// Builds the stats bar showing channel counts.
  Widget _buildStatsBar({bool compact = false}) {
    final vPad = compact ? 2.0 : 6.0;
    final hPad = compact ? 8.0 : 12.0;
    final iconSize = compact ? 11.0 : 14.0;
    return Consumer<ChannelProvider>(
      builder: (context, provider, _) {
        final base = Theme.of(context).textTheme.bodySmall;
        final style = compact ? base?.copyWith(fontSize: 11) : base;
        return Container(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(AppLocalizations.of(context)!.channelCount(provider.channels.length), style: style),
              Row(
                children: [
                  Icon(Icons.favorite, size: iconSize, color: Colors.red.shade300),
                  const SizedBox(width: 4),
                  Text(
                    '${provider.favoritesCount}',
                    style: style?.copyWith(color: Colors.red.shade300),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    AppLocalizations.of(context)!.workingCount(provider.workingCount),
                    style: style?.copyWith(color: Colors.green),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  bool _shouldShowWatchNow(ChannelProvider provider) {
    return !provider.hasActiveFilters && provider.channels.isNotEmpty;
  }

  bool _isWatchNowWorking(Channel channel) {
    final status = channel.status.toLowerCase();
    return status != 'broken' && status != 'failed';
  }

  bool _categoryHasAvailabilityWarning(List<Channel> channels, String category) {
    final categoryChannels = channels
        .where((c) => (c.category ?? '').toLowerCase() == category.toLowerCase())
        .toList();
    if (categoryChannels.isEmpty) return false;

    final failingCount = categoryChannels.where((channel) {
      final failureRate = channel.failureRate;
      if (failureRate != null) {
        return failureRate > 0.5;
      }
      return !_isWatchNowWorking(channel);
    }).length;

    return failingCount / categoryChannels.length > 0.5;
  }

  Widget _buildWatchNowSections(
    List<Channel> channels, {
    required ValueChanged<Channel> onChannelTap,
    bool compact = false,
  }) {
    final working = channels.where(_isWatchNowWorking).toList();
    final sports = working.where((c) => c.category == 'Sports').take(15).toList();
    final movies = working.where((c) => c.category == 'Movies').take(15).toList();
    final news = working.where((c) => c.category == 'News').take(15).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (working.isNotEmpty)
          _buildHorizontalSection(
            context.l10n.popularNow,
            working.take(15).toList(),
            onChannelTap: onChannelTap,
            compact: compact,
          ),
        if (sports.isNotEmpty)
          _buildHorizontalSection(
            context.l10n.categorySports,
            sports,
            showAvailabilityWarning: _categoryHasAvailabilityWarning(channels, 'Sports'),
            onChannelTap: onChannelTap,
            compact: compact,
          ),
        if (movies.isNotEmpty)
          _buildHorizontalSection(
            context.l10n.categoryMovies,
            movies,
            showAvailabilityWarning: _categoryHasAvailabilityWarning(channels, 'Movies'),
            onChannelTap: onChannelTap,
            compact: compact,
          ),
        if (news.isNotEmpty)
          _buildHorizontalSection(
            context.l10n.categoryNews,
            news,
            showAvailabilityWarning: _categoryHasAvailabilityWarning(channels, 'News'),
            onChannelTap: onChannelTap,
            compact: compact,
          ),
      ],
    );
  }

  Widget _buildHorizontalSection(
    String title,
    List<Channel> channels, {
    required ValueChanged<Channel> onChannelTap,
    bool showAvailabilityWarning = false,
    bool compact = false,
  }) {
    final titleStyle = compact
        ? Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)
        : Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);
    final cardHeight = compact ? 104.0 : 120.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 8 : 12, compact ? 8 : 10, compact ? 8 : 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                Text(title, style: titleStyle),
                if (showAvailabilityWarning)
                  Text(
                    context.l10n.availabilityWarning,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
                      fontSize: compact ? 10 : 11,
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: cardHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: channels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final channel = channels[index];
                return _buildWatchNowCard(
                  channel,
                  compact: compact,
                  onTap: () => onChannelTap(channel),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWatchNowCard(
    Channel channel, {
    required VoidCallback onTap,
    bool compact = false,
  }) {
    final meta = [
      if ((channel.category ?? '').isNotEmpty) channel.category!,
      if ((channel.country ?? '').isNotEmpty && channel.country != 'Unknown') channel.country!,
    ].join(' • ');
    final width = compact ? 146.0 : 164.0;
    final logoSize = compact ? 26.0 : 30.0;

    return SizedBox(
      width: width,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(compact ? 10 : 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: logoSize / 2,
                      backgroundColor: channel.isWorking ? Colors.green : Colors.grey,
                      child: ClipOval(
                        child: SafeChannelLogo(
                          url: channel.logo,
                          size: logoSize,
                          fallbackIcon: channel.mediaType == 'Radio' ? Icons.radio : Icons.tv,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.circle,
                      size: 8,
                      color: _isWatchNowWorking(channel) ? Colors.green : Colors.grey,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12 : 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  meta.isEmpty ? context.l10n.workingFirst : meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
                    fontSize: compact ? 10.5 : 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Pull-to-refresh: fetch channels + check for app updates.
  Future<void> _onRefreshChannels() async {
    final provider = context.read<ChannelProvider>();
    await provider.fetchChannels();
  }

  /// Builds the channel list/grid content (loading, empty, or populated).
  /// Wrapped in RefreshIndicator for pull-to-refresh.
  Widget _buildChannelList({bool useGridView = false}) {
    return Consumer<ChannelProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 64,
                  height: 64,
                  child: CircularProgressIndicator(
                    strokeWidth: 6,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  context.l10n.loadingChannels,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.pleaseWait,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
                  ),
                ),
              ],
            ),
          );
        }

        if (provider.channels.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.tv_off,
                    size: 96,
                    color: Theme.of(context).colorScheme.primary.withOpacity(0.3),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    context.l10n.noChannelsFound,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.adjustFiltersHint,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),
                  FilledButton.icon(
                    onPressed: () => provider.fetchChannels(),
                    icon: const Icon(Icons.refresh),
                    label: Text(AppLocalizations.of(context)!.refreshChannels),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (useGridView) {
          final showWatchNow = _shouldShowWatchNow(provider);
          return RefreshIndicator(
            onRefresh: _onRefreshChannels,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (showWatchNow)
                  SliverToBoxAdapter(
                    child: _buildWatchNowSections(
                      provider.channels,
                      onChannelTap: (channel) {
                        _playChannel(channel, provider.channels.indexOf(channel));
                      },
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.all(8),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      childAspectRatio: 3.5,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 4,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final channel = provider.channels[index];
                        return Card(
                          margin: const EdgeInsets.all(0),
                          child: ChannelTile(
                            channel: channel,
                            onTap: () => _playChannel(channel, index),
                          ),
                        );
                      },
                      childCount: provider.channels.length,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final showWatchNow = _shouldShowWatchNow(provider);
        final headerCount = showWatchNow ? 1 : 0;

        return RefreshIndicator(
          onRefresh: _onRefreshChannels,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: provider.channels.length + headerCount,
            itemBuilder: (context, index) {
              if (showWatchNow && index == 0) {
                return _buildWatchNowSections(
                  provider.channels,
                  onChannelTap: (channel) {
                    _playChannel(channel, provider.channels.indexOf(channel));
                  },
                );
              }

              final channelIndex = index - headerCount;
              final channel = provider.channels[channelIndex];
              return ChannelTile(
                channel: channel,
                onTap: () => _playChannel(channel, channelIndex),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildCompactWatchNowList(
    ChannelProvider provider, {
    required void Function(Channel channel, int index) onTap,
  }) {
    final showWatchNow = _shouldShowWatchNow(provider);
    final headerCount = showWatchNow ? 1 : 0;

    return ListView.builder(
      itemCount: provider.channels.length + headerCount,
      itemBuilder: (context, index) {
        if (showWatchNow && index == 0) {
          return _buildWatchNowSections(
            provider.channels,
            compact: true,
            onChannelTap: (channel) {
              final channelIndex = provider.channels.indexOf(channel);
              if (channelIndex >= 0) {
                onTap(channel, channelIndex);
              }
            },
          );
        }

        final channelIndex = index - headerCount;
        final channel = provider.channels[channelIndex];
        final isSelected = _tabletSelectedChannel?.url == channel.url;
        return Container(
          color: isSelected
              ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.3)
              : null,
          child: ChannelTile(
            channel: channel,
            compact: true,
            onTap: () => onTap(channel, channelIndex),
          ),
        );
      },
    );
  }

  /// Landscape layout: side-by-side with filter sidebar (left) and channel list (right).
  /// Phone landscape layout: channel list (left) + embedded player (right).
  /// Filters accessible via drawer (swipe from left or tap filter icon).
  /// Search lives in the AppBar in this mode, so the body is list-only.
  Widget _buildLandscapeBody() {
    return Column(
      children: [
        if (!_playerFullscreen) _buildScanProgress(),
        if (!_playerFullscreen) _buildErrorBanner(),
        Expanded(
          child: Row(
            children: [
              // Left panel: stats + channel list (search is in the AppBar)
              if (!_playerFullscreen)
              Expanded(
                flex: 2,
                child: Column(
                  children: [
                    _buildStatsBar(compact: true),
                    Expanded(
                      child: Consumer<ChannelProvider>(
                        builder: (context, provider, _) {
                          if (provider.isLoading) {
                            return const Center(child: CircularProgressIndicator());
                          }
                          if (provider.channels.isEmpty) {
                            return Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.tv_off, size: 36,
                                      color: Theme.of(context).colorScheme.primary.withOpacity(0.3)),
                                  const SizedBox(height: 8),
                                  Text(AppLocalizations.of(context)!.noChannels, style: const TextStyle(fontSize: 12)),
                                ],
                              ),
                            );
                          }
                          return _buildCompactWatchNowList(
                            provider,
                            onTap: (channel, index) {
                              setState(() {
                                _tabletSelectedChannel = channel;
                                _tabletSelectedIndex = index;
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              if (!_playerFullscreen)
                VerticalDivider(width: 1, color: Theme.of(context).dividerColor),
              // Right panel: embedded player
              Expanded(
                flex: 3,
                child: _tabletSelectedChannel != null
                    ? PlayerScreen(
                        key: ValueKey(_tabletSelectedChannel!.url),
                        channel: _tabletSelectedChannel!,
                        channelList: context.read<ChannelProvider>().channels,
                        channelIndex: _tabletSelectedIndex,
                        embedded: true,
                        onFullscreenChanged: (fs) {
                          if (mounted) setState(() => _playerFullscreen = fs);
                        },
                      )
                    : Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.play_circle_outline, size: 64,
                                color: Theme.of(context).colorScheme.primary.withOpacity(0.3)),
                            const SizedBox(height: 12),
                            Text(AppLocalizations.of(context)!.selectChannel,
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                    color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5))),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Filter drawer for phone landscape mode.
  Widget _buildFilterDrawer() {
    return Drawer(
      width: 280,
      child: SafeArea(
        child: Consumer<ChannelProvider>(
          builder: (context, provider, _) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.filter_list, size: 20),
                      const SizedBox(width: 8),
                      Text(AppLocalizations.of(context)!.filters, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const Spacer(),
                      if (provider.hasActiveFilters)
                        TextButton(
                          onPressed: () {
                            _searchController.clear();
                            provider.clearFilters();
                          },
                          child: Text(AppLocalizations.of(context)!.clearAll, style: const TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        FilterDropdown(
                          value: provider.selectedMediaType,
                          items: provider.mediaTypes,
                          labelBuilder: (value) => filterLabel(context.l10n, value),
                          hint: context.l10n.mediaType,
                          icon: Icons.live_tv,
                          onChanged: (value) => provider.setMediaType(value!),
                        ),
                        const SizedBox(height: 8),
                        FilterDropdown(
                          value: provider.selectedStatus,
                          items: provider.statusOptions,
                          labelBuilder: (value) => filterLabel(context.l10n, value),
                          hint: context.l10n.status,
                          icon: Icons.check_circle_outline,
                          onChanged: (value) => provider.setStatus(value!),
                        ),
                        const SizedBox(height: 8),
                        FilterDropdown(
                          value: provider.selectedCategory,
                          items: provider.categories,
                          hint: context.l10n.category,
                          icon: Icons.category,
                          onChanged: (value) => provider.setCategory(value!),
                        ),
                        const SizedBox(height: 8),
                        FilterDropdown(
                          value: provider.selectedCountry,
                          items: provider.countries,
                          hint: context.l10n.country,
                          icon: Icons.flag,
                          onChanged: (value) => provider.setCountry(value!),
                        ),
                        const SizedBox(height: 8),
                        FilterDropdown(
                          value: provider.selectedLanguage,
                          items: provider.languages,
                          hint: context.l10n.language,
                          icon: Icons.language,
                          onChanged: (value) => provider.setLanguage(value!),
                        ),
                        const SizedBox(height: 12),
                        FilterChip(
                          label: Text(
                            context.l10n.favoritesCount(provider.favoritesCount),
                            style: TextStyle(
                              fontSize: 12,
                              color: provider.showFavoritesOnly ? Colors.amber.shade900 : null,
                            ),
                          ),
                          selected: provider.showFavoritesOnly,
                          selectedColor: Colors.amber.shade100,
                          avatar: Icon(
                            provider.showFavoritesOnly ? Icons.star : Icons.star_border,
                            size: 18,
                            color: provider.showFavoritesOnly ? Colors.amber.shade700 : null,
                          ),
                          onSelected: (_) => provider.toggleFavoritesFilter(),
                        ),
                        const SizedBox(height: 8),
                        FilterChip(
                          label: Text(AppLocalizations.of(context)!.showAllChannels),
                          selected: provider.showAllChannels,
                          avatar: Icon(
                            provider.showAllChannels ? Icons.visibility : Icons.visibility_off,
                            size: 18,
                          ),
                          onSelected: (_) => provider.toggleShowAllChannels(),
                        ),
                        // Recently played
                        if (_recentChannels.isNotEmpty) ...[
                          const Divider(height: 16),
                          Row(
                            children: [
                              Icon(Icons.history, size: 14,
                                  color: Theme.of(context).colorScheme.primary),
                              const SizedBox(width: 4),
                              Text(AppLocalizations.of(context)!.recentlyPlayed,
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.bold)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: _recentChannels.take(5).map((entry) {
                              final name = entry['name'] as String? ?? '';
                              final url = entry['url'] as String? ?? '';
                              final country = entry['country'] as String? ?? '';
                              final category = entry['category'] as String? ?? '';
                              return ActionChip(
                                avatar: const Icon(Icons.play_circle_fill, size: 14),
                                label: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11)),
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  Navigator.pop(context); // Close drawer
                                  final channel = Channel(
                                    name: name, url: url,
                                    country: country.isNotEmpty ? country : null,
                                    category: category.isNotEmpty ? category : null,
                                    logo: entry['logo'] as String?,
                                  );
                                  setState(() {
                                    _tabletSelectedChannel = channel;
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Portrait layout: vertical stack with search, filters, and channel list.
  Widget _buildPortraitBody() {
    return Column(
      children: [
        _buildScanProgress(),
        _buildErrorBanner(),
        _buildSearchBar(),
        // Collapsible filter header
        InkWell(
          onTap: () => setState(() => _filtersCollapsed = !_filtersCollapsed),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 2.0),
            child: Row(
              children: [
                Icon(
                  _filtersCollapsed ? Icons.expand_more : Icons.expand_less,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  context.l10n.filters,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Consumer<ChannelProvider>(
                  builder: (context, provider, _) {
                    if (provider.hasActiveFilters) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          context.l10n.active,
                          style: TextStyle(
                            fontSize: 10,
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
        // Filters section — collapsible
        if (!_filtersCollapsed) ...[
        Consumer<ChannelProvider>(
          builder: (context, provider, _) {
            return _buildFilters(provider, false);
          },
        ),
        // Clear Filters Button (BL-008)
        Consumer<ChannelProvider>(
          builder: (context, provider, _) {
            if (provider.hasActiveFilters) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
                child: OutlinedButton.icon(
                  onPressed: () {
                    _searchController.clear();
                    provider.clearFilters();
                  },
                  icon: const Icon(Icons.clear_all, size: 18),
                  label: Text(AppLocalizations.of(context)!.clearFilters),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 36),
                  ),
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
        ],
        _buildStatsBar(compact: true),
        // Recently Played Section (collapsible)
        if (_recentChannels.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _recentCollapsed = !_recentCollapsed),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        _recentCollapsed ? Icons.expand_more : Icons.expand_less,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.history, size: 14,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 4),
                      Text(
                        context.l10n.recentlyPlayedCount(_recentChannels.length),
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!_recentCollapsed)
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: _recentChannels.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (context, index) {
                      final entry = _recentChannels[index];
                      final name = entry['name'] as String? ?? '';
                      final url = entry['url'] as String? ?? '';
                      final country = entry['country'] as String? ?? '';
                      final category = entry['category'] as String? ?? '';
                      return ActionChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        avatar: const Icon(Icons.play_circle_fill, size: 16),
                        labelStyle: const TextStyle(fontSize: 12),
                        label: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        tooltip: [name, country, category]
                            .where((s) => s.isNotEmpty)
                            .join(' • '),
                        onPressed: () {
                          final channel = Channel(
                            name: name,
                            url: url,
                            country: country.isNotEmpty ? country : null,
                            category: category.isNotEmpty ? category : null,
                            logo: entry['logo'] as String?,
                          );
                          _playChannel(channel);
                        },
                      );
                    },
                  ),
                ),
              const Divider(height: 1),
            ],
          ),
        // Channel List
        Expanded(
          child: _buildChannelList(),
        ),
      ],
    );
  }

  /// Tablet landscape layout: channel list (flex: 2) + embedded player panel (flex: 3).
  Widget _buildTabletLandscapeBody() {
    return Column(
      children: [
        if (!_playerFullscreen) _buildScanProgress(),
        if (!_playerFullscreen) _buildErrorBanner(),
        Expanded(
          child: Row(
            children: [
              // Left: channel list panel
              if (!_playerFullscreen)
              Expanded(
                flex: 2,
                child: Column(
                  children: [
                    _buildSearchBar(padding: 8.0),
                    Consumer<ChannelProvider>(
                      builder: (context, provider, _) {
                        return _buildFilters(provider, true);
                      },
                    ),
                    _buildStatsBar(),
                    Expanded(
                      child: Consumer<ChannelProvider>(
                        builder: (context, provider, _) {
                          if (provider.isLoading) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          if (provider.channels.isEmpty) {
                            return Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.tv_off, size: 48,
                                      color: Theme.of(context).colorScheme.primary.withOpacity(0.3)),
                                  const SizedBox(height: 12),
                                  Text(AppLocalizations.of(context)!.noChannelsFound),
                                ],
                              ),
                            );
                          }
                          return _buildCompactWatchNowList(
                            provider,
                            onTap: (channel, index) {
                              setState(() {
                                _tabletSelectedChannel = channel;
                                _tabletSelectedIndex = index;
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              // Divider between panels
              if (!_playerFullscreen)
              VerticalDivider(
                width: 1,
                color: Theme.of(context).dividerColor,
              ),
              // Right: embedded player panel
              Expanded(
                flex: 3,
                child: _tabletSelectedChannel != null
                    ? PlayerScreen(
                        key: ValueKey(_tabletSelectedChannel!.url),
                        channel: _tabletSelectedChannel!,
                        channelList: context.read<ChannelProvider>().channels,
                        channelIndex: _tabletSelectedIndex,
                        embedded: true,
                        onFullscreenChanged: (fs) {
                          if (mounted) setState(() => _playerFullscreen = fs);
                        },
                      )
                    : Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.play_circle_outline,
                              size: 80,
                              color: Theme.of(context).colorScheme.primary.withOpacity(0.3),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              context.l10n.selectChannelToPlay,
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              context.l10n.tapChannelHint,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.3),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Tablet portrait layout: 2-column grid with larger channel tiles.
  Widget _buildTabletPortraitBody() {
    return Column(
      children: [
        _buildScanProgress(),
        _buildErrorBanner(),
        _buildSearchBar(),
        // Collapsible filter header (tablet portrait)
        InkWell(
          onTap: () => setState(() => _filtersCollapsed = !_filtersCollapsed),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 2.0),
            child: Row(
              children: [
                Icon(
                  _filtersCollapsed ? Icons.expand_more : Icons.expand_less,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  context.l10n.filters,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Consumer<ChannelProvider>(
                  builder: (context, provider, _) {
                    if (provider.hasActiveFilters) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          context.l10n.active,
                          style: TextStyle(
                            fontSize: 10,
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
        if (!_filtersCollapsed) ...[
        Consumer<ChannelProvider>(
          builder: (context, provider, _) {
            return _buildFilters(provider, false);
          },
        ),
        // Clear Filters Button
        Consumer<ChannelProvider>(
          builder: (context, provider, _) {
            if (provider.hasActiveFilters) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
                child: OutlinedButton.icon(
                  onPressed: () {
                    _searchController.clear();
                    provider.clearFilters();
                  },
                  icon: const Icon(Icons.clear_all, size: 18),
                  label: Text(AppLocalizations.of(context)!.clearFilters),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 36),
                  ),
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
        ],
        _buildStatsBar(),
        // Recently Played Section
        if (_recentChannels.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.history, size: 16,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    Text(
                      context.l10n.recentlyPlayed,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 52,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: _recentChannels.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final entry = _recentChannels[index];
                    final name = entry['name'] as String? ?? '';
                    final url = entry['url'] as String? ?? '';
                    final country = entry['country'] as String? ?? '';
                    final category = entry['category'] as String? ?? '';
                    return ActionChip(
                      avatar: const Icon(Icons.play_circle_fill, size: 18),
                      label: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      tooltip: [name, country, category]
                          .where((s) => s.isNotEmpty)
                          .join(' • '),
                      onPressed: () {
                        final channel = Channel(
                          name: name,
                          url: url,
                          country: country.isNotEmpty ? country : null,
                          category: category.isNotEmpty ? category : null,
                          logo: entry['logo'] as String?,
                        );
                        _playChannel(channel);
                      },
                    );
                  },
                ),
              ),
              const Divider(height: 1),
            ],
          ),
        // Channel Grid (2 columns for tablet portrait)
        Expanded(
          child: _buildChannelList(useGridView: true),
        ),
      ],
    );
  }

  /// Builds the filter dropdowns layout for portrait mode.
  Widget _buildFilters(ChannelProvider provider, bool isLandscape) {
    // Portrait: original two-row layout
    return Padding(
      key: _filterAreaKey,
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
      child: Column(
        children: [
          // First row: Type, Status, Category, Country
          Row(
            children: [
              // Media Type Filter (TV/Radio)
              Expanded(
                child: FilterDropdown(
                  value: provider.selectedMediaType,
                  items: provider.mediaTypes,
                          labelBuilder: (value) => filterLabel(context.l10n, value),
                  hint: context.l10n.mediaType,
                  icon: Icons.live_tv,
                  onChanged: (value) => provider.setMediaType(value!),
                ),
              ),
              const SizedBox(width: 8),
              // Channel Status Filter (Working/Failed/Unchecked)
              Expanded(
                child: FilterDropdown(
                  value: provider.selectedStatus,
                  items: provider.statusOptions,
                          labelBuilder: (value) => filterLabel(context.l10n, value),
                  hint: context.l10n.status,
                  icon: Icons.check_circle_outline,
                  onChanged: (value) => provider.setStatus(value!),
                ),
              ),
              const SizedBox(width: 8),
              // Category Dropdown
              Expanded(
                flex: 2,
                child: FilterDropdown(
                  value: provider.selectedCategory,
                  items: provider.categories,
                  hint: context.l10n.category,
                  icon: Icons.category,
                  onChanged: (value) => provider.setCategory(value!),
                ),
              ),
              const SizedBox(width: 8),
              // Country Dropdown
              Expanded(
                flex: 2,
                child: FilterDropdown(
                  value: provider.selectedCountry,
                  items: provider.countries,
                  hint: context.l10n.country,
                  icon: Icons.flag,
                  onChanged: (value) => provider.setCountry(value!),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Second row: Language filter (BL-017) + Favorites toggle
          Row(
            children: [
              Expanded(
                child: FilterDropdown(
                  value: provider.selectedLanguage,
                  items: provider.languages,
                  hint: context.l10n.language,
                  icon: Icons.language,
                  onChanged: (value) => provider.setLanguage(value!),
                ),
              ),
              const SizedBox(width: 8),
              // Favorites toggle button
              FilterChip(
                label: Text(
                  context.l10n.favoritesCount(provider.favoritesCount),
                  style: TextStyle(
                    fontSize: 12,
                    color: provider.showFavoritesOnly
                        ? Colors.amber.shade900
                        : null,
                  ),
                ),
                selected: provider.showFavoritesOnly,
                selectedColor: Colors.amber.shade100,
                avatar: Icon(
                  provider.showFavoritesOnly
                      ? Icons.star
                      : Icons.star_border,
                  size: 18,
                  color: provider.showFavoritesOnly
                      ? Colors.amber.shade700
                      : null,
                ),
                onSelected: (_) => provider.toggleFavoritesFilter(),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text(AppLocalizations.of(context)!.showAllChannels),
                selected: provider.showAllChannels,
                avatar: Icon(
                  provider.showAllChannels ? Icons.visibility : Icons.visibility_off,
                  size: 18,
                ),
                onSelected: (_) => provider.toggleShowAllChannels(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _playChannel(Channel channel, [int? index]) {
    final parentalService = ParentalControlsService.instance;

    // Check if channel is blocked by parental controls
    if (parentalService.isChannelBlocked(category: channel.category)) {
      _showParentalPinForChannel(channel, index);
      return;
    }

    _navigateToPlayer(channel, index);
  }

  /// Show PIN dialog to unlock a blocked channel.
  Future<void> _showParentalPinForChannel(Channel channel, [int? index]) async {
    final verified = await PinDialog.show(
      context,
      title: context.l10n.contentBlocked,
      subtitle: context.l10n.contentBlockedHint,
      onSubmit: (pin) async {
        return ParentalControlsService.instance.verifyPin(pin);
      },
    );
    if (verified && mounted) {
      _navigateToPlayer(channel, index);
    }
  }

  void _navigateToPlayer(Channel channel, [int? index]) {
    // Boost scan priority for this channel's country
    if (channel.country != null && channel.country!.isNotEmpty) {
      final provider = Provider.of<ChannelProvider>(context, listen: false);
      provider.boostCountry(channel.country!);
    }
    final provider = Provider.of<ChannelProvider>(context, listen: false);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PlayerScreen(
          channel: channel,
          channelList: provider.channels,
          channelIndex: index,
        ),
      ),
    ).then((_) {
      // Refresh recently played after returning from player
      _loadRecentHistory();
    });
  }

  void _showAboutDialog() async {
    String version = '2.3.2';
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      version = packageInfo.version;
    } catch (_) {}
    if (!mounted) return;
    showAboutDialog(
      context: context,
      applicationName: 'TV Viewer',
      applicationVersion: version,
      applicationIcon: const Icon(Icons.tv, size: 48),
      children: [
        Text(
          context.l10n.appDescription,
        ),
        const SizedBox(height: 16),
        Text(
          context.l10n.builtWithFlutter,
          style: TextStyle(fontStyle: FontStyle.italic),
        ),
      ],
    );
  }

  /// Legacy sort options bottom sheet (#145)
  void _showSortOptions() {
    final provider = context.read<ChannelProvider>();
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  context.l10n.sortChannels,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _buildSortOption(context, provider, context.l10n.sortSmart, SortField.smart, true),
              _buildSortOption(context, provider, context.l10n.sortNameAscending, SortField.name, true),
              _buildSortOption(context, provider, context.l10n.sortNameDescending, SortField.name, false),
              _buildSortOption(context, provider, context.l10n.recentlyAdded, SortField.recent, true),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSortOption(
    BuildContext context,
    ChannelProvider provider,
    String label,
    SortField field,
    bool ascending,
  ) {
    final isSelected = provider.sortField == field &&
        ((field != SortField.name) || provider.sortAscending == ascending);
    return ListTile(
      leading: Icon(
        isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: isSelected ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text(
        label,
        style: TextStyle(
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          color: isSelected ? Theme.of(context).colorScheme.primary : null,
        ),
      ),
      onTap: () {
        provider.setSortField(field);
        provider.setSortDirection(ascending);
        Navigator.pop(context);
      },
    );
  }
}
