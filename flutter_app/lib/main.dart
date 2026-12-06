import 'dart:async';
import 'dart:io' show HttpException, SocketException;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'l10n/l10n.dart';
import 'screens/home_screen.dart';
import 'providers/channel_provider.dart';
import 'utils/logger_service.dart';
import 'di/service_locator.dart';
import 'services/analytics_service.dart';
import 'services/background_audio_service.dart';
import 'services/crashlytics_service.dart';
import 'services/parental_controls_service.dart';
import 'utils/error_classification.dart';

void main() async {
  final appStartTime = DateTime.now(); // Perf: measure app startup time
  WidgetsFlutterBinding.ensureInitialized();
  
  // Initialize logger service first (before DI container)
  await LoggerService.instance.initialize(minLogLevel: LogLevel.info);
  logger.info('TV Viewer app starting...');
  
  // Initialize dependency injection container
  try {
    await setupServiceLocator();
    logger.info('Dependency injection initialized');
  } catch (e, stackTrace) {
    logger.error('DI setup failed (non-fatal, using fallback)', e, stackTrace);
  }
  
  // Initialize background audio service (foreground notification for playback)
  try {
    await initAudioService(
      localizationsForLocale(WidgetsBinding.instance.platformDispatcher.locale),
    );
    logger.info('Background audio service initialized');
  } catch (e) {
    logger.warning('Audio service init failed (non-fatal)', e);
  }
  
  // Initialize parental controls (fail-safe — uses defaults on error)
  try {
    await ParentalControlsService.instance.initialize();
    logger.info('Parental controls initialized');
  } catch (e) {
    logger.warning('Parental controls init failed (non-fatal)', e);
  }
  
  // Initialize analytics (fail-safe — never blocks app startup)
  try {
    await analytics.initialize();
    await analytics.trackAppLaunch();
    await analytics.trackActivationMilestone('first_launch');
    await analytics.trackActivationMilestone('first_return_visit');
    await analytics.trackSessionStart();
    // Perf: report startup time
    final startupMs = DateTime.now().difference(appStartTime).inMilliseconds;
    analytics.trackPerformance('app_startup', startupMs);
  } catch (e) {
    logger.warning('Analytics init failed (non-fatal)', e);
  }
  
  // Initialize crashlytics service (fail-safe — uses fallback logger)
  try {
    await CrashlyticsService.instance.initialize();
    logger.info('Crashlytics service initialized');
  } catch (e) {
    logger.warning('Crashlytics init failed (non-fatal)', e);
  }
  
  void reportUnhandledError(dynamic error, StackTrace? stackTrace) {
    final errorText = error.toString();
    final isNetworkError = error is SocketException ||
        error is HttpException ||
        errorText.contains('ClientException') ||
        errorText.contains('SocketException') ||
        errorText.contains('Connection') ||
        errorText.contains('Network is unreachable');

    if (isNetworkError) {
      analytics.trackError(
        error,
        stackTrace,
        severity: 'warning',
        isHandled: false,
      );
      crashlytics.recordError(
        error,
        stackTrace,
        reason: 'Unhandled network error',
        fatal: false,
      );
      return;
    }

    if (isRecoverableImageDecodeError(error)) {
      analytics.trackError(
        error,
        stackTrace,
        context: 'image_decode',
        severity: 'warning',
        isHandled: true,
      );
      crashlytics.recordError(
        error,
        stackTrace,
        reason: 'Recoverable image decode error',
        fatal: false,
      );
      return;
    }

    analytics.trackCrash(error, stackTrace);
    crashlytics.recordError(error, stackTrace, fatal: true);
  }

  // Wrap app in error zone to catch all errors
  runZonedGuarded(() {
    // Catch Flutter framework errors
    FlutterError.onError = (FlutterErrorDetails details) {
      logger.error(
        'Flutter framework error',
        details.exception,
        details.stack,
      );
      reportUnhandledError(details.exception, details.stack);
    };
    
    runApp(const TVViewerApp());
  }, (error, stackTrace) {
    // Catch async errors not caught by Flutter
    logger.error('Uncaught async error', error, stackTrace);
    reportUnhandledError(error, stackTrace);
  });
}

class TVViewerApp extends StatelessWidget {
  const TVViewerApp({super.key});

  static ThemeData _buildLightTheme() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1565C0),
      brightness: Brightness.light,
    );
    
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      textTheme: ThemeData.light().textTheme.apply(
        fontFamilyFallback: ['Roboto', 'Noto Sans', 'Noto Sans Hebrew', 'sans-serif'],
      ),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
      ),
      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 2,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  static ThemeData _buildDarkTheme() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1565C0),
      brightness: Brightness.dark,
    );
    
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      textTheme: ThemeData.dark().textTheme.apply(
        fontFamilyFallback: ['Roboto', 'Noto Sans', 'Noto Sans Hebrew', 'sans-serif'],
      ),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
      ),
      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 2,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ChannelProvider(),
      child: MaterialApp(
        title: 'TV Viewer',
        builder: (context, child) {
          BackgroundAudioHandler.instance?.updateLocalizations(context.l10n);
          return child!;
        },
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        debugShowCheckedModeBanner: false,
        theme: _buildLightTheme(),
        darkTheme: _buildDarkTheme(),
        themeMode: ThemeMode.system,
        home: const HomeScreen(),
      ),
    );
  }
}
