import 'dart:io';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';

import '../l10n/l10n.dart';

/// Error codes for categorizing different types of errors
class ErrorCode {
  // Network errors (ERR_NET_xxx)
  static const String noInternet = 'ERR_NET_001';
  static const String timeout = 'ERR_NET_002';
  static const String serverError = 'ERR_NET_003';
  static const String notFound = 'ERR_NET_004';
  static const String unauthorized = 'ERR_NET_005';
  static const String forbidden = 'ERR_NET_006';
  static const String connectionRefused = 'ERR_NET_007';
  
  // Stream errors (ERR_STREAM_xxx)
  static const String streamNotAvailable = 'ERR_STREAM_001';
  static const String streamTimeout = 'ERR_STREAM_002';
  static const String streamFormatUnsupported = 'ERR_STREAM_003';
  static const String streamInitFailed = 'ERR_STREAM_004';
  static const String streamPlaybackError = 'ERR_STREAM_005';
  static const String streamCodecError = 'ERR_STREAM_006';
  
  // M3U/Playlist errors (ERR_M3U_xxx)
  static const String m3uInvalid = 'ERR_M3U_001';
  static const String m3uEmpty = 'ERR_M3U_002';
  static const String m3uParseFailed = 'ERR_M3U_003';
  static const String m3uNoChannels = 'ERR_M3U_004';
  
  // Storage errors (ERR_STORAGE_xxx)
  static const String storageFailed = 'ERR_STORAGE_001';
  static const String cacheReadFailed = 'ERR_STORAGE_002';
  static const String cacheWriteFailed = 'ERR_STORAGE_003';
  
  // General errors (ERR_GEN_xxx)
  static const String unknown = 'ERR_GEN_001';
  static const String invalidInput = 'ERR_GEN_002';
  static const String permissionDenied = 'ERR_GEN_003';
}

/// Application-specific error class with user-friendly messages and recovery suggestions
class AppError implements Exception {
  final String code;
  final LocalizedMessage _userMessage;
  final String technicalDetails;
  final LocalizedMessage _recoverySuggestion;
  final Exception? originalException;
  final StackTrace? stackTrace;
  
  AppError({
    required this.code,
    required LocalizedMessage userMessage,
    required this.technicalDetails,
    required LocalizedMessage recoverySuggestion,
    this.originalException,
    this.stackTrace,
  }) : _userMessage = userMessage,
       _recoverySuggestion = recoverySuggestion;

  String get userMessage => _userMessage(englishLocalizations);
  String get recoverySuggestion => _recoverySuggestion(englishLocalizations);
  String localizedUserMessage(AppLocalizations l10n) => _userMessage(l10n);
  String localizedRecoverySuggestion(AppLocalizations l10n) => _recoverySuggestion(l10n);
  
  @override
  String toString() {
    return 'AppError($code): $userMessage';
  }
  
  /// Get formatted details for logging
  String getDetailedLog() {
    final buffer = StringBuffer();
    buffer.writeln('Error Code: $code');
    buffer.writeln('User Message: $userMessage');
    buffer.writeln('Technical Details: $technicalDetails');
    buffer.writeln('Recovery Suggestion: $recoverySuggestion');
    
    if (originalException != null) {
      buffer.writeln('Original Exception: $originalException');
    }
    
    if (stackTrace != null) {
      buffer.writeln('Stack Trace:\n$stackTrace');
    }
    
    return buffer.toString();
  }
}

/// Main error handler service
class ErrorHandler {
  /// Convert any exception to an AppError with user-friendly message
  static AppError handle(dynamic error, [StackTrace? stackTrace]) {
    if (error is AppError) {
      return error;
    }
    
    // Network errors
    if (error is SocketException) {
      return _handleSocketException(error, stackTrace);
    }
    
    if (error is TimeoutException) {
      return _handleTimeoutException(error, stackTrace);
    }
    
    if (error is http.ClientException) {
      return _handleClientException(error, stackTrace);
    }
    
    if (error is HttpException) {
      return _handleHttpException(error, stackTrace);
    }
    
    // Format errors
    if (error is FormatException) {
      return _handleFormatException(error, stackTrace);
    }
    
    // File system errors
    if (error is FileSystemException) {
      return _handleFileSystemException(error, stackTrace);
    }
    
    // Video player errors (PlatformException from video_player)
    if (error is PlatformException) {
      return _handleVideoPlayerException(error, stackTrace);
    }
    
    // Generic error
    return AppError(
      code: ErrorCode.unknown,
      userMessage: (l10n) => l10n.unexpectedError,
      technicalDetails: error.toString(),
      recoverySuggestion: (l10n) => l10n.unexpectedErrorRecovery,
      originalException: error is Exception ? error : null,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle SocketException (no internet, connection refused, etc.)
  static AppError _handleSocketException(SocketException error, StackTrace? stackTrace) {
    String code;
    LocalizedMessage userMessage;
    LocalizedMessage recoverySuggestion;
    
    if (error.osError?.errorCode == 7 || error.osError?.errorCode == 8) {
      // No address associated with hostname / nodename nor servname provided
      code = ErrorCode.noInternet;
      userMessage = (l10n) => l10n.noInternetDetected;
      recoverySuggestion = (l10n) => l10n.wifiRecovery;
    } else if (error.osError?.errorCode == 111 || error.osError?.errorCode == 61) {
      // Connection refused
      code = ErrorCode.connectionRefused;
      userMessage = (l10n) => l10n.cannotConnectServer;
      recoverySuggestion = (l10n) => l10n.serverDownRecovery;
    } else {
      code = ErrorCode.noInternet;
      userMessage = (l10n) => l10n.networkProblem;
      recoverySuggestion = (l10n) => l10n.networkProblemRecovery;
    }
    
    return AppError(
      code: code,
      userMessage: userMessage,
      technicalDetails: 'SocketException: ${error.message} (OS Error: ${error.osError})',
      recoverySuggestion: recoverySuggestion,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle TimeoutException
  static AppError _handleTimeoutException(TimeoutException error, StackTrace? stackTrace) {
    return AppError(
      code: ErrorCode.timeout,
      userMessage: (l10n) => l10n.connectionTimedOut,
      technicalDetails: 'TimeoutException: ${error.message}',
      recoverySuggestion: (l10n) => l10n.timeoutRecovery,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle HTTP ClientException
  static AppError _handleClientException(http.ClientException error, StackTrace? stackTrace) {
    return AppError(
      code: ErrorCode.serverError,
      userMessage: (l10n) => l10n.serverCommunicationFailed,
      technicalDetails: 'ClientException: ${error.message}',
      recoverySuggestion: (l10n) => l10n.internetRetryRecovery,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle HttpException
  static AppError _handleHttpException(HttpException error, StackTrace? stackTrace) {
    return AppError(
      code: ErrorCode.serverError,
      userMessage: (l10n) => l10n.serverCommunicationError,
      technicalDetails: 'HttpException: ${error.message}',
      recoverySuggestion: (l10n) => l10n.serverIssueRecovery,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle FormatException (parsing errors)
  static AppError _handleFormatException(FormatException error, StackTrace? stackTrace) {
    return AppError(
      code: ErrorCode.m3uInvalid,
      userMessage: (l10n) => l10n.invalidDataFormat,
      technicalDetails: 'FormatException: ${error.message}',
      recoverySuggestion: (l10n) => l10n.dataFormatRecovery,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle FileSystemException
  static AppError _handleFileSystemException(FileSystemException error, StackTrace? stackTrace) {
    return AppError(
      code: ErrorCode.storageFailed,
      userMessage: (l10n) => l10n.storageAccessFailed,
      technicalDetails: 'FileSystemException: ${error.message}',
      recoverySuggestion: (l10n) => l10n.storageAccessRecovery,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle video player PlatformException
  static AppError _handleVideoPlayerException(
    PlatformException error,
    StackTrace? stackTrace,
  ) {
    String code;
    LocalizedMessage userMessage;
    LocalizedMessage recoverySuggestion;
    
    final errorMessage = error.toString().toLowerCase();
    
    if (errorMessage.contains('format') || errorMessage.contains('codec')) {
      code = ErrorCode.streamCodecError;
      userMessage = (l10n) => l10n.unsupportedStreamFormat;
      recoverySuggestion = (l10n) => l10n.codecRecovery;
    } else if (errorMessage.contains('network') || errorMessage.contains('source')) {
      code = ErrorCode.streamNotAvailable;
      userMessage = (l10n) => l10n.streamUnavailable;
      recoverySuggestion = (l10n) => l10n.streamUnavailableRecovery;
    } else {
      code = ErrorCode.streamPlaybackError;
      userMessage = (l10n) => l10n.playbackErrorOccurred;
      recoverySuggestion = (l10n) => l10n.playbackRecovery;
    }
    
    return AppError(
      code: code,
      userMessage: userMessage,
      technicalDetails: 'VideoPlayerPlatformException: ${error.toString()}',
      recoverySuggestion: recoverySuggestion,
      originalException: error,
      stackTrace: stackTrace,
    );
  }
  
  /// Handle HTTP status code errors
  static AppError handleHttpStatusCode(int statusCode, String url) {
    String code;
    LocalizedMessage userMessage;
    LocalizedMessage recoverySuggestion;
    
    switch (statusCode) {
      case 400:
        code = ErrorCode.invalidInput;
        userMessage = (l10n) => l10n.invalidRequest;
        recoverySuggestion = (l10n) => l10n.invalidRequestRecovery;
        break;
      case 401:
        code = ErrorCode.unauthorized;
        userMessage = (l10n) => l10n.authenticationRequired;
        recoverySuggestion = (l10n) => l10n.authenticationRecovery;
        break;
      case 403:
        code = ErrorCode.forbidden;
        userMessage = (l10n) => l10n.accessDenied;
        recoverySuggestion = (l10n) => l10n.accessDeniedRecovery;
        break;
      case 404:
        code = ErrorCode.notFound;
        userMessage = (l10n) => l10n.contentNotFound;
        recoverySuggestion = (l10n) => l10n.contentNotFoundRecovery;
        break;
      case 500:
      case 502:
      case 503:
      case 504:
        code = ErrorCode.serverError;
        userMessage = (l10n) => l10n.serverError;
        recoverySuggestion = (l10n) => l10n.serverErrorRecovery;
        break;
      default:
        code = ErrorCode.serverError;
        userMessage = (l10n) => l10n.serverStatusError(statusCode);
        recoverySuggestion = (l10n) => l10n.serverUnexpectedRecovery;
    }
    
    return AppError(
      code: code,
      userMessage: userMessage,
      technicalDetails: 'HTTP $statusCode for URL: $url',
      recoverySuggestion: recoverySuggestion,
    );
  }
  
  /// Create custom M3U error
  static AppError m3uError(String type, String details) {
    String code;
    LocalizedMessage userMessage;
    LocalizedMessage recoverySuggestion;
    
    switch (type) {
      case 'empty':
        code = ErrorCode.m3uEmpty;
        userMessage = (l10n) => l10n.playlistEmpty;
        recoverySuggestion = (l10n) => l10n.playlistEmptyRecovery;
        break;
      case 'invalid':
        code = ErrorCode.m3uInvalid;
        userMessage = (l10n) => l10n.invalidPlaylistFormat;
        recoverySuggestion = (l10n) => l10n.playlistFormatRecovery;
        break;
      case 'parse':
        code = ErrorCode.m3uParseFailed;
        userMessage = (l10n) => l10n.playlistParseFailed;
        recoverySuggestion = (l10n) => l10n.playlistParseRecovery;
        break;
      case 'no_channels':
        code = ErrorCode.m3uNoChannels;
        userMessage = (l10n) => l10n.noValidChannels;
        recoverySuggestion = (l10n) => l10n.noValidChannelsRecovery;
        break;
      default:
        code = ErrorCode.m3uParseFailed;
        userMessage = (l10n) => l10n.playlistError;
        recoverySuggestion = (l10n) => l10n.playlistRecovery;
    }
    
    return AppError(
      code: code,
      userMessage: userMessage,
      technicalDetails: details,
      recoverySuggestion: recoverySuggestion,
    );
  }
  
  /// Create custom stream error
  static AppError streamError(String type, String details) {
    String code;
    LocalizedMessage userMessage;
    LocalizedMessage recoverySuggestion;
    
    switch (type) {
      case 'not_available':
        code = ErrorCode.streamNotAvailable;
        userMessage = (l10n) => l10n.streamUnavailable;
        recoverySuggestion = (l10n) => l10n.streamAccessRecovery;
        break;
      case 'timeout':
        code = ErrorCode.streamTimeout;
        userMessage = (l10n) => l10n.streamLoadTimeout;
        recoverySuggestion = (l10n) => l10n.streamTimeoutRecovery;
        break;
      case 'format':
        code = ErrorCode.streamFormatUnsupported;
        userMessage = (l10n) => l10n.unsupportedStreamFormat;
        recoverySuggestion = (l10n) => l10n.streamFormatRecovery;
        break;
      case 'init_failed':
        code = ErrorCode.streamInitFailed;
        userMessage = (l10n) => l10n.streamInitFailed;
        recoverySuggestion = (l10n) => l10n.streamInitRecovery;
        break;
      default:
        code = ErrorCode.streamPlaybackError;
        userMessage = (l10n) => l10n.streamPlaybackError;
        recoverySuggestion = (l10n) => l10n.streamPlaybackRecovery;
    }
    
    return AppError(
      code: code,
      userMessage: userMessage,
      technicalDetails: details,
      recoverySuggestion: recoverySuggestion,
    );
  }
  
  /// Create storage error
  static AppError storageError(String operation, String details) {
    return AppError(
      code: ErrorCode.storageFailed,
      userMessage: (l10n) => l10n.storageOperationFailed,
      technicalDetails: '$operation: $details',
      recoverySuggestion: (l10n) => l10n.storageOperationRecovery,
    );
  }
}
