import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_viewer/l10n/l10n.dart';
import 'package:tv_viewer/models/channel.dart';
import 'package:tv_viewer/screens/player_screen.dart';
import 'package:tv_viewer/services/analytics_service.dart';

class _CastOnlyChannel extends Channel {
  _CastOnlyChannel() : super(name: 'Cast test', urls: []);

  @override
  String get url => 'https://example.test/stream.m3u8';
}

void main() {
  testWidgets('cast failure uses the player context after the sheet is disposed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    const wakelock =
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
    final pending = Completer<bool>();
    var launched = false;
    messenger.setMockMethodCallHandler(launcher, (call) {
      if (call.method == 'launch') {
        launched = true;
        return pending.future;
      }
      return Future<bool>.value(true);
    });
    messenger.setMockMessageHandler(
      wakelock,
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(launcher, null);
      messenger.setMockMessageHandler(wakelock, null);
    });

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // Mute the repeating LIVE badge without disabling Navigator transitions.
        home: TickerMode(
          enabled: false,
          child: PlayerScreen(channel: _CastOnlyChannel()),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final menu = tester.widget<PopupMenuButton<String>>(
      find.byType(PopupMenuButton<String>),
    );
    menu.onSelected!('cast');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text(englishLocalizations.openOtherPlayer));
    await tester.tap(find.text(englishLocalizations.openOtherPlayer));
    await tester.pumpAndSettle();
    expect(launched, isTrue);
    expect(find.byType(BottomSheet), findsNothing);

    pending.completeError(PlatformException(code: 'no-player'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(englishLocalizations.urlCopiedCast), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
    await AnalyticsService.instance.dispose();
  });
}
