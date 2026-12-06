import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_viewer/services/analytics_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'short and whitespace country values do not break playback analytics',
    () async {
      SharedPreferences.setMockInitialValues({});
      final uploads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        uploads.addAll(
          (jsonDecode(request.body) as List).cast<Map<String, dynamic>>(),
        );
        return http.Response('', 201);
      });
      final analytics = AnalyticsService.instance;
      await http.runWithClient(() async {
        await analytics.initialize();
        await analytics.setEnabled(true);
        try {
          for (final country in ['', ' ', 'A', ' us ', 'Israel']) {
            await analytics.trackChannelPlay(
              'https://example.test/stream.m3u8',
              country: country,
            );
          }
          await analytics.flush();
          expect(
            uploads
                .where((event) => event['event_type'] == 'channel_play')
                .map((event) => (event['event_data'] as Map)['country']),
            ['XX', 'XX', 'XX', 'US', 'IL'],
          );
        } finally {
          await analytics.setEnabled(false);
          await analytics.dispose();
        }
      }, () => client);
    },
  );
}
