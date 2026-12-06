import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_viewer/l10n/l10n.dart';
import 'package:tv_viewer/screens/statistics_screen.dart';

void main() {
  for (final cached in ['', 'not json', '[]']) {
    testWidgets('invalid statistics cache recovers: "$cached"', (tester) async {
      SharedPreferences.setMockInitialValues({
        'stats_cache_public_v3': cached,
        'stats_cache_public_v3_time': DateTime.now().millisecondsSinceEpoch,
      });
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response('', 503);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const StatisticsScreen(),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byIcon(Icons.refresh), findsOneWidget);
        expect(requests, 2);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('stats_cache_public_v3'), isFalse);
        expect(prefs.containsKey('stats_cache_public_v3_time'), isFalse);
      }, () => client);
    });
  }
}
