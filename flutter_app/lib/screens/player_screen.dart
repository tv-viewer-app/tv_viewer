import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException, Platform, SocketException;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/background_audio_service.dart';
import '../services/pip_service.dart';
import '../services/analytics_service.dart';
import '../services/settings_service.dart';
import '../services/shared_db_service.dart';
import '../services/parental_controls_service.dart';
import '../services/watch_history_service.dart';
import '../widgets/live_badge.dart';
import '../widgets/pin_dialog.dart';
import '../widgets/quality_badge.dart';
import '../utils/error_handler.dart';
import '../utils/logger_service.dart';
import '../utils/prefs_lock.dart';
import '../constants.dart';

class _AnalyticsFailure {
  final String failureType;
  final int? httpStatus;
  final int sourceUrlIndex;
  final String rawError;

  const _AnalyticsFailure({
    required this.failureType,
    required this.sourceUrlIndex,
    required this.rawError,
    this.httpStatus,
  });
}

class PlayerScreen extends StatefulWidget {
  final Channel channel;
  final List<Channel>? channelList;
  final int? channelIndex;

  /// When true, this PlayerScreen is embedded inside another Scaffold
  /// (e.g. the home screen's tablet/landscape layout). The fullscreen toggle
  /// then notifies the parent via [onFullscreenChanged] so the parent can
  /// hide its surrounding chrome (#206).
  final bool embedded;

  /// Initial fullscreen value when [embedded] is true.
  final bool isFullscreen;

  /// Callback invoked when the user toggles fullscreen via the controls
  /// or a double-tap. Only meaningful when [embedded] is true.
  final ValueChanged<bool>? onFullscreenChanged;

  const PlayerScreen({
    super.key,
    required this.channel,
    this.channelList,
    this.channelIndex,
    this.embedded = false,
    this.isFullscreen = false,
    this.onFullscreenChanged,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  VideoPlayerController? _videoController;
  bool _isLoading = true;
  bool _isPlaying = false;
  bool _showControls = true;
  AppError? _error; // Changed to AppError for better error handling
  String? _resolution;
  String? _bitrate;
  double _volume = 1.0; // BL-018: Volume control
  bool _backgroundPlayback = false; // Continue playback when screen off
  Timer? _wakeLockTimer; // Periodic re-assertion of wake lock
  
  // Named listener for proper cleanup
  VoidCallback? _playerListener;
  
  // PiP service
  final PipService _pipService = PipService();
  bool _isPipMode = false;
  bool _isPipSupported = false;
  bool _reportSent = false; // Debounce: one report per player session
  bool _playAttemptTracked = false;
  bool _successfulPlayTracked = false;
  bool _terminalFailureTracked = false;
  DateTime? _playAttemptStartedAt;
  _AnalyticsFailure? _lastFailure;

  // Fullscreen toggle state (#189)
  // When true: orientations locked to landscape only.
  // When false: auto-rotation (portrait + landscape).
  bool _isFullscreen = false;

  /// Guard wrapper: only call setState when the widget is still mounted.
  /// Prevents "setState() called after dispose()" crashes (fixes #82).
  void _safeSetState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  String get _channelUrlHash => SharedDbService.hashUrl(widget.channel.url);

  // Channel navigation
  bool get _hasChannelList =>
      widget.channelList != null && widget.channelList!.length > 1;
  bool get _hasPrevious =>
      _hasChannelList && widget.channelIndex != null && widget.channelIndex! > 0;
  bool get _hasNext =>
      _hasChannelList &&
      widget.channelIndex != null &&
      widget.channelIndex! < widget.channelList!.length - 1;

  void _trackPlayAttemptIfNeeded() {
    if (_playAttemptTracked) return;
    _playAttemptTracked = true;
    _playAttemptStartedAt = DateTime.now();
    AnalyticsService.instance.trackChannelPlayAttempt(
      widget.channel.url,
      name: widget.channel.name,
      urlHash: _channelUrlHash,
      country: widget.channel.country ?? '',
      category: widget.channel.category ?? '',
    );
    AnalyticsService.instance.trackActivationMilestone('first_play_attempt');
  }

  void _trackSuccessfulPlayIfNeeded() {
    if (_successfulPlayTracked) return;
    _successfulPlayTracked = true;
    _terminalFailureTracked = false;
    AnalyticsService.instance.trackChannelPlay(
      widget.channel.url,
      name: widget.channel.name,
      urlHash: _channelUrlHash,
      country: widget.channel.country ?? '',
      category: widget.channel.category ?? '',
    );
    AnalyticsService.instance.trackActivationMilestone(
      'first_successful_play',
    );

    final startedAt = _playAttemptStartedAt;
    if (startedAt != null) {
      final latencyMs = DateTime.now().difference(startedAt).inMilliseconds;
      AnalyticsService.instance.trackStreamLatency(
        latencyMs,
        category: widget.channel.category ?? '',
        fromCache: _currentUrlIndex == widget.channel.workingUrlIndex,
      );
    }
  }

  void _trackTerminalFailure(_AnalyticsFailure failure, {String? errorCode}) {
    if (_terminalFailureTracked) return;
    _terminalFailureTracked = true;
    AnalyticsService.instance.trackChannelFail(
      widget.channel.url,
      failure.failureType,
      name: widget.channel.name,
      urlHash: _channelUrlHash,
      country: widget.channel.country ?? '',
      category: widget.channel.category ?? '',
      httpStatus: failure.httpStatus,
      sourceUrlIndex: failure.sourceUrlIndex,
      errorCode: errorCode ?? failure.rawError,
    );
  }

  void _showAlternativeSourceSnackbar() {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(context.l10n.tryingAlternativeSource),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      );
  }

  void _trackFallbackAttempt({
    required int failedIndex,
    required int nextIndex,
    required _AnalyticsFailure failure,
  }) {
    AnalyticsService.instance.trackEvent('channel_source_fallback', {
      'name': widget.channel.name,
      'url_hash': _channelUrlHash,
      'country': widget.channel.country ?? '',
      'category': widget.channel.category ?? '',
      'failed_source_index': failedIndex,
      'next_source_index': nextIndex,
      'failure_type': failure.failureType,
      if (failure.httpStatus != null) 'http_status': failure.httpStatus,
    });
  }

  int? _extractHttpStatus(String message) {
    final match = RegExp(r'\b(403|404|500|502|503)\b').firstMatch(message);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  _AnalyticsFailure _normalizeAnalyticsFailure(dynamic error, int sourceUrlIndex) {
    final appError = ErrorHandler.handle(error);
    final rawError = [
      error.toString(),
      if (error is AppError) error.technicalDetails,
      appError.technicalDetails,
    ].join(' ');
    final message = rawError.toLowerCase();
    final httpStatus = _extractHttpStatus(rawError);

    if (httpStatus == 403) {
      return _AnalyticsFailure(
        failureType: 'geo_blocked',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }
    if (httpStatus == 404) {
      return _AnalyticsFailure(
        failureType: 'not_found',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }
    if (httpStatus != null && const {500, 502, 503}.contains(httpStatus)) {
      return _AnalyticsFailure(
        failureType: 'server_error',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }
    if (error is TimeoutException ||
        error is SocketException ||
        appError.code == ErrorCode.timeout ||
        appError.code == ErrorCode.noInternet ||
        message.contains('timeoutexception') ||
        message.contains('timed out') ||
        message.contains('socketexception')) {
      return _AnalyticsFailure(
        failureType: 'timeout',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }
    if (error is FormatException ||
        appError.code == ErrorCode.m3uInvalid ||
        appError.code == ErrorCode.streamFormatUnsupported ||
        appError.code == ErrorCode.streamCodecError ||
        message.contains('formatexception') ||
        message.contains('unsupported') ||
        message.contains('codec') ||
        message.contains('format')) {
      return _AnalyticsFailure(
        failureType: 'format_error',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }
    if (error is HttpException ||
        appError.code == ErrorCode.serverError ||
        message.contains('500') ||
        message.contains('502') ||
        message.contains('503') ||
        message.contains('server error')) {
      return _AnalyticsFailure(
        failureType: 'server_error',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }
    if (appError.code == ErrorCode.connectionRefused ||
        message.contains('connection refused') ||
        message.contains('connection reset') ||
        message.contains('failed host lookup') ||
        message.contains('unable to connect') ||
        message.contains('network')) {
      return _AnalyticsFailure(
        failureType: 'connection_error',
        httpStatus: httpStatus,
        sourceUrlIndex: sourceUrlIndex,
        rawError: rawError,
      );
    }

    return _AnalyticsFailure(
      failureType: 'connection_error',
      httpStatus: httpStatus,
      sourceUrlIndex: sourceUrlIndex,
      rawError: rawError,
    );
  }

  void _attachPlayerListener(VideoPlayerController controller, int sourceUrlIndex) {
    _playerListener = () {
      if (!mounted || _videoController != controller) {
        return;
      }

      final value = controller.value;
      _safeSetState(() {
        _isPlaying = value.isPlaying;
      });

      if (value.isInitialized && value.isPlaying) {
        _trackSuccessfulPlayIfNeeded();
      }

      if (value.hasError && !_isLoading && !_isFallingBack) {
        _onPlaybackError(sourceUrlIndex, value.errorDescription ?? 'unknown');
      }
    };
    controller.addListener(_playerListener!);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isFullscreen = widget.isFullscreen;

    _trackPlayAttemptIfNeeded();
    _initializePlayer();
    _initializeWakeLock();
    _initializePip();
    _loadBackgroundPlaybackSetting(); // async — loads before user can background
    
    // Always attach to audio service for notification (even if background disabled)
    // This ensures the foreground service is ready before going to background
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureAudioServiceReady();
    });
    
    // Allow auto-rotation (portrait + landscape) for video playback
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
    
    // Auto-hide controls after 3 seconds
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && _isPlaying) {
        _safeSetState(() => _showControls = false);
      }
    });
  }
  
  /// Initialize wake lock to prevent screen from sleeping during playback
  Future<void> _initializeWakeLock() async {
    try {
      await WakelockPlus.enable();
      if (!mounted) return;
      // Also set native FLAG_KEEP_SCREEN_ON (more reliable on Android 14+)
      if (Platform.isAndroid) {
        const channel = MethodChannel('tv_viewer/wakelock');
        await channel.invokeMethod('enable');
      }
      logger.info('Wake lock enabled for ${widget.channel.name}');
    } catch (e) {
      logger.warning('Failed to enable wake lock', e);
    }
    if (!mounted) return;
    // Re-assert every 5 min in case Android silently drops it
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (mounted && _isPlaying) {
        WakelockPlus.enable();
        if (Platform.isAndroid) {
          const channel = MethodChannel('tv_viewer/wakelock');
          channel.invokeMethod('enable');
        }
      }
    });
  }

  /// Load background playback preference
  Future<void> _loadBackgroundPlaybackSetting() async {
    _backgroundPlayback = await SettingsService.instance.getBackgroundPlayback();
  }

  /// Pre-attach audio service so foreground service is ready for background transition
  void _ensureAudioServiceReady() {
    if (_videoController != null && _activeStreamUrl != null) {
      BackgroundAudioHandler.instance?.attachController(
        _videoController!,
        channelName: widget.channel.name,
        category: widget.channel.category,
        streamUrl: _activeStreamUrl,
      );
    }
  }
  
  /// Initialize PiP service
  Future<void> _initializePip() async {
    try {
      await _pipService.initialize();
      _safeSetState(() {
        _isPipSupported = _pipService.isSupported;
      });
      logger.info('PiP initialized - Supported: $_isPipSupported');
      
      // Check current PiP status
      try {
        final status = await _pipService.pipStatusFuture;
        if (status != null && mounted) {
          _safeSetState(() {
            _isPipMode = status == PiPStatus.enabled;
          });
        }
      } catch (_) {
        // PiP status check failed, ignore
      }
    } catch (e, stackTrace) {
      logger.error('Failed to initialize PiP', e, stackTrace);
    }
  }
  
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    
    // Handle app lifecycle changes
    switch (state) {
      case AppLifecycleState.paused:
        // App is in background (possibly in PiP)
        if (!_isPipMode && !_backgroundPlayback) {
          _videoController?.pause();
        } else if (_backgroundPlayback && _activeStreamUrl != null) {
          // Switch to just_audio for reliable background playback
          BackgroundAudioHandler.instance?.activateBackgroundAudio(_activeStreamUrl!);
        }
        break;
      case AppLifecycleState.resumed:
        // App is back in foreground
        if (BackgroundAudioHandler.instance?.isBackgroundActive == true) {
          // Deactivate background audio, resume video player
          BackgroundAudioHandler.instance?.deactivateBackgroundAudio();
        } else if (!_isPipMode && !_backgroundPlayback) {
          _videoController?.play();
        }
        // Re-assert wake lock — Android may drop it on background/resume (#190)
        _initializeWakeLock();
        break;
      default:
        break;
    }
  }

  int _currentUrlIndex = 0;
  String? _activeStreamUrl; // Currently playing stream URL for background audio
  final Set<int> _failedIndices = {}; // Track indices that failed this session
  bool _isFallingBack = false; // Prevent re-entrant fallback from listener
  
  Future<void> _initializePlayer({int? startIndex}) async {
    // Dispose existing controller before creating new one (fixes memory leak on retry)
    _disposeController();
    if (startIndex == null) {
      _playAttemptStartedAt = DateTime.now();
      _successfulPlayTracked = false;
      _terminalFailureTracked = false;
      _lastFailure = null;
    }
    
    final urls = widget.channel.urls;
    if (urls.isEmpty) {
      _safeSetState(() {
        _isLoading = false;
        _error = ErrorHandler.streamError('no_url', 'No stream URL available');
      });
      return;
    }
    
    // Use explicit startIndex (from fallback), or load preferred source
    if (startIndex != null) {
      _currentUrlIndex = startIndex.clamp(0, urls.length - 1);
    } else {
      final preferred = await loadPreferredSource(widget.channel);
      _currentUrlIndex = preferred.clamp(0, urls.length - 1);
      _failedIndices.clear(); // Fresh start — clear failed tracking
    }
    
    // Try each URL in order, starting from current index
    for (int attempt = 0; attempt < urls.length; attempt++) {
      final idx = (_currentUrlIndex + attempt) % urls.length;
      final streamUrl = urls[idx];
      
      logger.info('Trying URL $idx/${urls.length} for ${widget.channel.name}: $streamUrl');
      
      try {
        _disposeController();
        _videoController = VideoPlayerController.networkUrl(
          Uri.parse(streamUrl),
          httpHeaders: const {'User-Agent': appUserAgent},
        );

        await _videoController!.initialize().timeout(
          const Duration(seconds: 15),
          onTimeout: () {
            throw ErrorHandler.streamError(
              'timeout',
              'Stream timeout after 15s for URL $idx',
            );
          },
        );

        _attachPlayerListener(_videoController!, idx);
        _videoController!.setVolume(_volume);
        _videoController!.play();
        
        // Get video info
        final value = _videoController!.value;
        if (value.isInitialized) {
          _resolution = '${value.size.width.toInt()}x${value.size.height.toInt()}';
          logger.info('Stream initialized - URL $idx, Resolution: $_resolution');
        }

        _currentUrlIndex = idx;
        _activeStreamUrl = streamUrl;
        await _savePreferredSource(idx);
        
        _safeSetState(() {
          _isLoading = false;
          _isPlaying = true;
          _error = null;
        });

        // Record play in watch history
        WatchHistoryService.recordPlay({
          'name': widget.channel.name,
          'url': widget.channel.url,
          'country': widget.channel.country ?? '',
          'category': widget.channel.category ?? '',
          'logo': widget.channel.logo,
        });
        
        // Attach to background audio service for notification
        if (_backgroundPlayback) {
          BackgroundAudioHandler.instance?.attachController(
            _videoController!,
            channelName: widget.channel.name,
            category: widget.channel.category,
            streamUrl: streamUrl,
          );
        }
        
        // Report success
        _reportHealth(streamUrl, true);
        
        return; // Success — stop trying URLs
        
      } catch (e) {
        logger.warning('URL $idx failed for ${widget.channel.name}: $e');
        _failedIndices.add(idx);
        final failure = _normalizeAnalyticsFailure(e, idx);
        _lastFailure = failure;
        _reportHealth(streamUrl, false, failure.rawError);
        if (attempt < urls.length - 1) {
          final nextIdx = (_currentUrlIndex + attempt + 1) % urls.length;
          _showAlternativeSourceSnackbar();
          _trackFallbackAttempt(
            failedIndex: idx,
            nextIndex: nextIdx,
            failure: failure,
          );
        }
        // Continue to next URL
      }
    }
    
    // All URLs failed — track failure telemetry
    final failure = _lastFailure ?? _AnalyticsFailure(
      failureType: 'connection_error',
      sourceUrlIndex: _currentUrlIndex,
      rawError: 'all_urls_failed',
    );
    _trackTerminalFailure(failure, errorCode: 'all_urls_failed');
    final appError = ErrorHandler.streamError(
      'all_failed',
      'All ${urls.length} sources failed for ${widget.channel.name}',
    );
    logger.error('All URLs failed for ${widget.channel.name}');
    
    _safeSetState(() {
      _isLoading = false;
      _error = appError;
    });
  }
  
  void _onPlaybackError(int failedIndex, String error) {
    final urls = widget.channel.urls;
    _failedIndices.add(failedIndex);
    final failure = _normalizeAnalyticsFailure(error, failedIndex);
    _lastFailure = failure;
    _reportHealth(urls[failedIndex], false, failure.rawError);
    
    if (urls.length <= 1) {
      _trackTerminalFailure(failure);
      return;
    }
    
    // Find next untried source
    final nextIdx = (failedIndex + 1) % urls.length;
    if (_failedIndices.length >= urls.length) {
      // All sources have failed — show error with source selector
      logger.error('All sources exhausted for ${widget.channel.name}');
      _trackTerminalFailure(failure, errorCode: 'all_urls_failed');
      _safeSetState(() {
        _isLoading = false;
        _error = ErrorHandler.streamError(
          'all_failed',
          'All ${urls.length} sources failed',
        );
      });
      return;
    }
    
    logger.info('Auto-fallback: source #${failedIndex + 1} → #${nextIdx + 1} for ${widget.channel.name}');
    _showAlternativeSourceSnackbar();
    _trackFallbackAttempt(
      failedIndex: failedIndex,
      nextIndex: nextIdx,
      failure: failure,
    );
    _isFallingBack = true;
    _initializePlayer(startIndex: nextIdx).then((_) {
      _isFallingBack = false;
    });
  }
  
  void _reportHealth(String url, bool isWorking, [String? error]) async {
    // Fire-and-forget health reporting
    try {
      logger.info('Health report: ${widget.channel.name} url=${url.substring(0, url.length.clamp(0, 40))} working=$isWorking');
      
      // 1. ALWAYS save to LOCAL cache FIRST (primary source of truth)
      await PrefsLock.instance.guardWrite(() async {
        final lockedPrefs = await SharedPreferences.getInstance();
        final json = lockedPrefs.getString('channel_health_cache');
        Map<String, dynamic> healthMap = {};

        if (json != null) {
          healthMap = jsonDecode(json) as Map<String, dynamic>;
        }

        final urlHash = SharedDbService.hashUrl(url);
        healthMap[urlHash] = {
          'status': isWorking ? 'working' : 'failed',
          'lastChecked': DateTime.now().toUtc().toIso8601String(),
          'responseTimeMs': null,
        };

        await lockedPrefs.setString('channel_health_cache', jsonEncode(healthMap));
      }, operation: 'player health cache');
      logger.debug('Saved health status to LOCAL cache: working=$isWorking');
      
      // 2. THEN report to Supabase (SECONDARY, optional, fire-and-forget)
      SharedDbService.reportChannelStatus(
        url: url,
        status: isWorking ? 'working' : 'failed',
        responseTimeMs: null,
      );
    } catch (e) {
      // Silently ignore errors - never block playback
      logger.debug('Health report error (non-critical): $e');
    }
  }
  
  /// Report current channel as broken to Supabase. Debounced: one per session.
  void _reportBroken() {
    if (_reportSent) return;
    _safeSetState(() => _reportSent = true);
    
    final urlHash = SharedDbService.hashUrl(widget.channel.url);
    SharedDbService.reportBrokenChannel(urlHash);
    
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(context.l10n.brokenReportThanks),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }
  
  void _disposeController() {
    if (_videoController != null) {
      if (_playerListener != null) {
        _videoController!.removeListener(_playerListener!);
        _playerListener = null;
      }
      // Detach from background audio service
      BackgroundAudioHandler.instance?.detachController();
      _videoController!.dispose();
      _videoController = null;
    }
  }

  void _togglePlayPause() {
    if (_videoController == null) return;

    if (_videoController!.value.isPlaying) {
      _videoController!.pause();
    } else {
      _videoController!.play();
      // Re-assert wake lock when user resumes playback (#190)
      _initializeWakeLock();
    }
  }

  /// Toggle forced-landscape "fullscreen" view (#189).
  /// On entry: lock to landscape orientations only and hide system UI.
  /// On exit: restore auto-rotation and immersive mode.
  Future<void> _toggleFullscreen() async {
    final goingFullscreen = !_isFullscreen;
    _safeSetState(() {
      _isFullscreen = goingFullscreen;
    });
    // Notify embedding parent (home screen) so it can hide its chrome (#206).
    widget.onFullscreenChanged?.call(goingFullscreen);
    if (goingFullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
    }
  }

  void _setVolume(double volume) {
    _safeSetState(() {
      _volume = volume;
    });
    _videoController?.setVolume(volume);
  }

  /// Switch to a specific source URL by index and save as preferred
  void _switchSource(int index) {
    if (index == _currentUrlIndex) return;
    if (index < 0 || index >= widget.channel.urls.length) return;
    
    logger.info('Switching to source #${index + 1} for ${widget.channel.name}');
    AnalyticsService.instance.trackFeature('switch_source');
    
    _currentUrlIndex = index;

    // Reinitialize player with the selected URL
    _disposeController();
    _safeSetState(() {
      _isLoading = true;
      _error = null;
    });
    _initializePlayerWithUrl(widget.channel.urls[index]);
  }

  /// Navigate to the previous channel in the list
  void _previousChannel() {
    if (!_hasPrevious) return;
    final newIndex = widget.channelIndex! - 1;
    final newChannel = widget.channelList![newIndex];
    _navigateToChannel(newChannel, newIndex);
  }

  /// Navigate to the next channel in the list
  void _nextChannel() {
    if (!_hasNext) return;
    final newIndex = widget.channelIndex! + 1;
    final newChannel = widget.channelList![newIndex];
    _navigateToChannel(newChannel, newIndex);
  }

  void _navigateToChannel(Channel channel, int index) {
    // Check parental controls before navigating to the next/previous channel
    final parentalService = ParentalControlsService.instance;
    if (parentalService.isChannelBlocked(category: channel.category)) {
      _showParentalBlockForNavigation(channel, index);
      return;
    }

    _disposeController();
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => PlayerScreen(
          channel: channel,
          channelList: widget.channelList,
          channelIndex: index,
        ),
        transitionDuration: const Duration(milliseconds: 200),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  /// Show PIN dialog when navigating to a blocked channel.
  Future<void> _showParentalBlockForNavigation(Channel channel, int index) async {
    final verified = await PinDialog.show(
      context,
      title: context.l10n.contentBlocked,
      subtitle: context.l10n.contentBlockedHint,
      onSubmit: (pin) async {
        return ParentalControlsService.instance.verifyPin(pin);
      },
    );
    if (verified && mounted) {
      _disposeController();
      Navigator.pushReplacement(
        context,
        PageRouteBuilder(
          pageBuilder: (_, __, ___) => PlayerScreen(
            channel: channel,
            channelList: widget.channelList,
            channelIndex: index,
          ),
          transitionDuration: const Duration(milliseconds: 200),
          transitionsBuilder: (_, anim, __, child) =>
              FadeTransition(opacity: anim, child: child),
        ),
      );
    }
  }

  /// Initialize player with a specific URL (used by source switcher)
  Future<void> _initializePlayerWithUrl(String streamUrl) async {
    try {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(streamUrl),
        httpHeaders: const {'User-Agent': appUserAgent},
      );
      
      await controller.initialize();
      
      if (!mounted) {
        controller.dispose();
        return;
      }
      
      _videoController = controller;
      _activeStreamUrl = streamUrl;
      final resolvedIndex = widget.channel.urls.indexOf(streamUrl);
      if (resolvedIndex >= 0) {
        _currentUrlIndex = resolvedIndex;
        await _savePreferredSource(resolvedIndex);
      }
      _attachPlayerListener(controller, resolvedIndex >= 0 ? resolvedIndex : _currentUrlIndex);
      controller.setVolume(_volume);
      controller.play();
      
      _reportHealth(streamUrl, true);
      
      _safeSetState(() {
        _isLoading = false;
        _isPlaying = true;
        _error = null;
      });
    } catch (e) {
      logger.error('Failed to play source: $streamUrl', e);
      final resolvedIndex = widget.channel.urls.indexOf(streamUrl);
      _trackTerminalFailure(
        _normalizeAnalyticsFailure(e, resolvedIndex >= 0 ? resolvedIndex : _currentUrlIndex),
      );
      _safeSetState(() {
        _isLoading = false;
        _error = ErrorHandler.streamError('source_fail', e.toString());
      });
    }
  }

  Future<void> _savePreferredSource(int index) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'preferred_source_${widget.channel.name.toLowerCase().hashCode}';
      await prefs.safeSetInt(key, index);
    } catch (_) {}
  }

  static Future<int> loadPreferredSource(Channel channel) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'preferred_source_${channel.name.toLowerCase().hashCode}';
      return prefs.getInt(key) ?? channel.workingUrlIndex;
    } catch (_) {
      return channel.workingUrlIndex;
    }
  }
  
  void _toggleControls() {
    _safeSetState(() {
      _showControls = !_showControls;
    });
    
    if (_showControls) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted && _isPlaying) {
          _safeSetState(() => _showControls = false);
        }
      });
    }
  }

  void _openInExternalPlayer() async {
    final streamUrl = widget.channel.url;
    final channelName = widget.channel.name;
    logger.info('Opening $channelName in external player');

    // Security: Validate URL scheme before launching external player
    const allowedSchemes = ['http', 'https', 'rtmp', 'rtsp', 'mms'];
    final uri = Uri.tryParse(streamUrl);
    if (uri == null || !allowedSchemes.contains(uri.scheme.toLowerCase())) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.invalidStreamUrl)),
        );
      }
      return;
    }

    if (Platform.isAndroid) {
      // Use Android intent with video/* MIME type to open in VLC/media player (not browser)
      try {
        const platform = MethodChannel('tv_viewer/intent');
        final result = await platform.invokeMethod('openInVideoPlayer', {
          'url': streamUrl,
          'title': channelName,
          'package': 'org.videolan.vlc', // Try VLC first
        });
        if (result == true) {
          logger.info('Opened in VLC');
          return;
        }
      } catch (e) {
        logger.debug('VLC intent failed: $e');
      }

      // Fallback: open with any video player via ACTION_VIEW + video/* MIME type
      try {
        const platform = MethodChannel('tv_viewer/intent');
        final result = await platform.invokeMethod('openInVideoPlayer', {
          'url': streamUrl,
          'title': channelName,
        });
        if (result == true) {
          logger.info('Opened in video player via chooser');
          return;
        }
      } catch (e) {
        logger.debug('Video intent failed: $e');
      }

      // Last resort: vlc:// custom scheme
      try {
        final vlcUri = Uri.parse('vlc://$streamUrl');
        if (await launchUrl(vlcUri, mode: LaunchMode.externalApplication)) {
          return;
        }
      } catch (_) {}
    } else {
      // Non-Android: use url_launcher
      try {
        await launchUrl(Uri.parse(streamUrl), mode: LaunchMode.externalApplication);
        return;
      } catch (_) {}
    }

    // All methods failed
    if (mounted) {
      Clipboard.setData(ClipboardData(text: streamUrl));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.noExternalPlayer),
          duration: Duration(seconds: 4),
        ),
      );
    }
  }
  
  void _showCastDialog() {
    final streamUrl = widget.channel.url;
    final channelName = widget.channel.name;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SingleChildScrollView(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[600],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(context.l10n.castChannel((channelName).toString()),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white),
            ),
            const SizedBox(height: 20),
            // Open in VLC (which has built-in cast)
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(context);
                  // Open in VLC — user can cast from VLC's Renderer menu
                  if (Platform.isAndroid) {
                    try {
                      const platform = MethodChannel('tv_viewer/intent');
                      await platform.invokeMethod('openInVideoPlayer', {
                        'url': streamUrl,
                        'title': channelName,
                        'package': 'org.videolan.vlc',
                      });
                      return;
                    } catch (_) {}
                    // Fallback to vlc:// scheme
                    try {
                      await launchUrl(Uri.parse('vlc://$streamUrl'), mode: LaunchMode.externalApplication);
                      return;
                    } catch (_) {}
                  }
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text(this.context.l10n.vlcNotFound)),
                    );
                  }
                },
                icon: const Icon(Icons.cast),
                label: Text(context.l10n.castViaVlc),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  backgroundColor: Colors.blue[700],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              context.l10n.vlcCastInstructions,
              style: TextStyle(fontSize: 12, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            // Open in any video player
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  Navigator.pop(context);
                  if (Platform.isAndroid) {
                    try {
                      const platform = MethodChannel('tv_viewer/intent');
                      await platform.invokeMethod('openInVideoPlayer', {
                        'url': streamUrl,
                        'title': channelName,
                      });
                      return;
                    } catch (_) {}
                  }
                  try {
                    await launchUrl(Uri.parse(streamUrl), mode: LaunchMode.externalNonBrowserApplication);
                  } catch (_) {
                    Clipboard.setData(ClipboardData(text: streamUrl));
                    if (mounted) {
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        SnackBar(content: Text(this.context.l10n.urlCopiedCast)),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.open_in_new),
                label: Text(context.l10n.openOtherPlayer),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            // Copy URL
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: streamUrl));
                  Navigator.pop(context);
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    SnackBar(content: Text(this.context.l10n.streamUrlCopied)),
                  );
                },
                icon: const Icon(Icons.copy, size: 18),
                label: Text(context.l10n.copyStreamUrl),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      )),
    );
  }

  /// Enable PiP mode
  Future<void> _enablePip() async {
    if (!_isPipSupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.pipUnsupported),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    
    // Calculate aspect ratio from video
    Rational aspectRatio = const Rational(16, 9); // Default
    if (_videoController != null && _videoController!.value.isInitialized) {
      final videoSize = _videoController!.value.size;
      aspectRatio = _pipService.calculateAspectRatio(videoSize);
    }
    
    // Enter PiP mode
    final success = await _pipService.enablePip(aspectRatio: aspectRatio);
    
    if (success) {
      // Hide controls in PiP mode
      _safeSetState(() {
        _showControls = false;
      });
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.pipFailed),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }
  
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    
    // Disable wake lock
    _wakeLockTimer?.cancel();
    WakelockPlus.disable();
    if (Platform.isAndroid) {
      const channel = MethodChannel('tv_viewer/wakelock');
      channel.invokeMethod('disable');
    }
    
    // Restore orientation
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    
    _disposeController();
    super.dispose();
  }

  Future<bool> _handleBack() async {
    if (_isFullscreen) {
      _toggleFullscreen();
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: _handleBack,
      child: Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _toggleControls,
        onDoubleTap: _toggleFullscreen,
        onLongPress: _togglePlayPause,
        child: Stack(
          children: [
            // Video or error
            Center(child: _buildVideoWidget()),

            // Top bar with controls
            if (_showControls)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black54, Colors.transparent],
                    ),
                  ),
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.arrow_back, color: Colors.white),
                            iconSize: 22,
                            padding: const EdgeInsets.all(6),
                            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            onPressed: () async {
                              if (await _handleBack()) {
                                if (mounted) Navigator.pop(context);
                              }
                            },
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    const LiveBadge(),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        widget.channel.name,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          fontFamilyFallback: ['Roboto', 'Noto Sans', 'Noto Sans Hebrew', 'sans-serif'],
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: [
                                    if (_resolution != null || widget.channel.resolution != null) ...[
                                      QualityBadge(
                                        resolution: _resolution ?? widget.channel.resolution,
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    if (widget.channel.formattedBitrate != null)
                                      Text(
                                        widget.channel.formattedBitrate!,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 11,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          // Fullscreen toggle stays on the top bar as the
                          // primary visible CTA. Secondary actions live in
                          // the overflow menu to keep the top bar readable
                          // on narrow phones (#209).
                          IconButton(
                            icon: Icon(
                              _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                              color: Colors.white,
                            ),
                            iconSize: 22,
                            padding: const EdgeInsets.all(6),
                            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            tooltip: _isFullscreen ? context.l10n.exitFullscreen : context.l10n.fullscreen,
                            onPressed: _toggleFullscreen,
                          ),
                          // Overflow menu — Cast / Report / External / PiP
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, color: Colors.white),
                            iconSize: 22,
                            padding: const EdgeInsets.all(6),
                            tooltip: context.l10n.more,
                            onSelected: (v) {
                              switch (v) {
                                case 'pip':
                                  _enablePip();
                                  break;
                                case 'cast':
                                  _showCastDialog();
                                  break;
                                case 'report':
                                  if (!_reportSent) _reportBroken();
                                  break;
                                case 'external':
                                  _openInExternalPlayer();
                                  break;
                              }
                            },
                            itemBuilder: (ctx) => [
                              if (_isPipSupported && !_isPipMode)
                                PopupMenuItem(
                                  value: 'pip',
                                  child: ListTile(
                                    leading: Icon(Icons.picture_in_picture_alt),
                                    title: Text(context.l10n.pictureInPicture),
                                    dense: true,
                                  ),
                                ),
                              PopupMenuItem(
                                value: 'cast',
                                child: ListTile(
                                  leading: Icon(Icons.cast),
                                  title: Text(context.l10n.cast),
                                  dense: true,
                                ),
                              ),
                              PopupMenuItem(
                                value: 'report',
                                enabled: !_reportSent,
                                child: ListTile(
                                  leading: Icon(
                                    _reportSent ? Icons.check_circle : Icons.report_problem,
                                    color: _reportSent ? Colors.green : Colors.amber,
                                  ),
                                  title: Text(_reportSent ? context.l10n.reported : context.l10n.reportBroken),
                                  dense: true,
                                ),
                              ),
                              PopupMenuItem(
                                value: 'external',
                                child: ListTile(
                                  leading: Icon(Icons.open_in_new),
                                  title: Text(context.l10n.openExternalApp),
                                  dense: true,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Play/Pause indicator (tappable so users have a play/pause affordance
            // now that double-tap toggles fullscreen — #189)
            if (!_isLoading && _error == null && _showControls)
              Center(
                child: GestureDetector(
                  onTap: _togglePlayPause,
                  child: AnimatedOpacity(
                    opacity: _isPlaying ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 300),
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(50),
                      ),
                      child: Icon(
                        _isPlaying ? Icons.pause : Icons.play_arrow,
                        color: Colors.white,
                        size: 50,
                      ),
                    ),
                  ),
                ),
              ),
               
            // Bottom control bar with volume slider (BL-018)
            if (_showControls && !_isLoading && _error == null)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Transport controls: prev / play-pause / next (#209)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (_hasChannelList)
                                IconButton(
                                  icon: Icon(
                                    Icons.skip_previous,
                                    color: _hasPrevious ? Colors.white : Colors.white24,
                                  ),
                                  iconSize: 32,
                                  tooltip: context.l10n.previousChannel,
                                  onPressed: _hasPrevious ? _previousChannel : null,
                                ),
                              const SizedBox(width: 12),
                              IconButton(
                                icon: Icon(
                                  _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                                  color: Colors.white,
                                ),
                                iconSize: 44,
                                tooltip: _isPlaying ? context.l10n.pause : context.l10n.play,
                                onPressed: _togglePlayPause,
                              ),
                              const SizedBox(width: 12),
                              if (_hasChannelList)
                                IconButton(
                                  icon: Icon(
                                    Icons.skip_next,
                                    color: _hasNext ? Colors.white : Colors.white24,
                                  ),
                                  iconSize: 32,
                                  tooltip: context.l10n.nextChannel,
                                  onPressed: _hasNext ? _nextChannel : null,
                                ),
                            ],
                          ),
                        ),
                      // Volume control
                      Row(
                        children: [
                          Icon(
                            _volume == 0
                                ? Icons.volume_off
                                : _volume < 0.5
                                    ? Icons.volume_down
                                    : Icons.volume_up,
                            color: Colors.white,
                            size: 20,
                          ),
                          Expanded(
                            child: Slider(
                              value: _volume,
                              min: 0.0,
                              max: 1.0,
                              onChanged: _setVolume,
                              activeColor: Colors.white,
                              inactiveColor: Colors.white30,
                            ),
                          ),
                          Text(
                            '${(_volume * 100).round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Source selector (when multiple URLs available)
                      if (widget.channel.urls.length > 1)
                        Row(
                          children: [
                            const Icon(Icons.stream, color: Colors.white70, size: 18),
                            const SizedBox(width: 10),
                            Text(
                              context.l10n.sourceLabel,
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: SizedBox(
                                height: 32,
                                child: ListView.builder(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: widget.channel.urls.length,
                                  itemBuilder: (context, index) {
                                    final isActive = index == _currentUrlIndex;
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          onTap: () => _switchSource(index),
                                          borderRadius: BorderRadius.circular(16),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isActive
                                                  ? Colors.white
                                                  : Colors.white.withOpacity(0.15),
                                              borderRadius: BorderRadius.circular(16),
                                              border: Border.all(
                                                color: isActive
                                                    ? Colors.white
                                                    : Colors.white.withOpacity(0.3),
                                                width: 1.5,
                                              ),
                                            ),
                                            child: Text(
                                              '${index + 1}',
                                              style: TextStyle(
                                                color: isActive
                                                    ? Colors.black87
                                                    : Colors.white,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      if (widget.channel.urls.length > 1) const SizedBox(height: 8),
                      // Info text
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.info_outline, color: Colors.white54, size: 14),
                          const SizedBox(width: 4),
                          Text(
                            context.l10n.playerGestureHint,
                            style: TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildVideoWidget() {
    if (_isLoading) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 72,
            height: 72,
            child: CircularProgressIndicator(
              color: Colors.white,
              strokeWidth: 5,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            context.l10n.loadingStream,
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.pleaseWait,
            style: TextStyle(
              color: Colors.white60,
              fontSize: 13,
            ),
          ),
        ],
      );
    }

    if (_error != null) {
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.error_outline,
                  size: 72,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                _error!.localizedUserMessage(context.l10n),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withOpacity(0.15),
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.lightbulb_outline,
                            size: 18,
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          context.l10n.whatToDo,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _error!.localizedRecoverySuggestion(context.l10n),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 14,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                context.l10n.errorCodeLabel((_error!.code).toString()),
                style: const TextStyle(
                  color: Colors.white30,
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
              // Issue #61: Source selector on error screen
              if (widget.channel.urls.length > 1) ...[
                const SizedBox(height: 28),
                Text(
                  context.l10n.tryDifferentSource,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 44,
                  child: ListView.builder(
                    shrinkWrap: true,
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.channel.urls.length,
                    itemBuilder: (context, index) {
                      final isCurrent = index == _currentUrlIndex;
                      return Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: isCurrent ? null : () {
                              // Clear failed state and try this source
                              _failedIndices.clear();
                              _switchSource(index);
                            },
                            borderRadius: BorderRadius.circular(22),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? Colors.red.withOpacity(0.2)
                                    : Colors.white.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: isCurrent
                                      ? Colors.red.withOpacity(0.5)
                                      : Colors.white.withOpacity(0.3),
                                  width: 1.5,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isCurrent ? Icons.close : Icons.play_arrow,
                                    size: 18,
                                    color: isCurrent
                                        ? Colors.white38
                                        : Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    context.l10n.sourceNumber(index + 1),
                                    style: TextStyle(
                                      color: isCurrent
                                          ? Colors.white38
                                          : Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 32),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      _safeSetState(() {
                        _isLoading = true;
                        _error = null;
                      });
                      _initializePlayer();
                    },
                    icon: const Icon(Icons.refresh),
                    label: Text(context.l10n.retry),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 14,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openInExternalPlayer,
                    icon: const Icon(Icons.open_in_new),
                    label: Text(context.l10n.externalPlayer),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withOpacity(0.5),
                        width: 1.5,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (_videoController != null && _videoController!.value.isInitialized) {
      // Radio channels: show channel name + radio icon instead of black video
      if (widget.channel.mediaType == 'Radio') {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.08),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _isPlaying ? Icons.radio : Icons.radio_outlined,
                  size: 72,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  widget.channel.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    fontFamilyFallback: ['Roboto', 'Noto Sans', 'Noto Sans Hebrew', 'sans-serif'],
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (widget.channel.country != null) ...[
                const SizedBox(height: 8),
                Text(
                  widget.channel.country!,
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 14,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (_isPlaying)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(5, (i) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Container(
                      width: 4,
                      height: 12.0 + (i % 3) * 8,
                      decoration: BoxDecoration(
                        color: Colors.white54,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  )),
                ),
            ],
          ),
        );
      }

      return AspectRatio(
        aspectRatio: _videoController!.value.aspectRatio,
        child: VideoPlayer(_videoController!),
      );
    }

    return Text(
      context.l10n.playerNotInitialized,
      style: TextStyle(color: Colors.white),
    );
  }
}
