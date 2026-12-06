# TV Viewer - Flutter Android App

A native Android IPTV streaming application built with Flutter.

## Features

- 🌍 Discovers free IPTV streams from open repositories
- ✓ Validates stream availability in background
- 🔍 Search and filter channels by category
- 📺 Built-in video player with full controls
- 📱 Optimized for Android (Samsung Galaxy S24 Ultra compatible)
- 🎨 Material You design with dark/light theme support

## Building

### Requirements

- Flutter SDK 3.44.4 (Dart 3.12.2, matching CI and the committed dependency lock)
- Android SDK 36
- Java 17

### Build APK

```bash
cd flutter_app
flutter pub get --enforce-lockfile
flutter build apk --release --split-per-abi --no-tree-shake-icons
```

The ABI-specific APKs will be in `build/app/outputs/flutter-apk/` for armeabi-v7a, arm64-v8a, and x86_64.

### Build via GitHub Actions

CI compiles a debug APK and validates release APKs, ABI version codes, and app-bundle packaging without publishing those artifacts. Official signed APKs and bundles are published through the versioned Release Gate workflow.

## Project Structure

```
flutter_app/
├── lib/
│   ├── main.dart           # App entry point
│   ├── models/
│   │   └── channel.dart    # Channel data model
│   ├── providers/
│   │   └── channel_provider.dart  # State management
│   ├── screens/
│   │   ├── home_screen.dart    # Main channel list
│   │   └── player_screen.dart  # Video player
│   └── services/
│       └── m3u_service.dart    # M3U parsing & HTTP
├── android/                # Android-specific config
└── pubspec.yaml           # Dependencies
```

## Dependencies

- `video_player` - Native video playback
- `chewie` - Video player UI controls
- `provider` - State management
- `http` / `dio` - HTTP client
- `shared_preferences` - Local storage
