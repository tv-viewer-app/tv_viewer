import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_viewer/l10n/l10n.dart';
import 'package:tv_viewer/models/epg_info.dart';
import 'package:tv_viewer/utils/error_handler.dart';
import 'package:tv_viewer/widgets/filter_dropdown.dart';
import 'package:tv_viewer/widgets/pin_dialog.dart';

void main() {
  test('stored errors and EPG placeholders resolve in the presentation locale', () {
    final error = ErrorHandler.handle(const SocketException('technical detail'));
    final program = EpgInfo.placeholder(isNow: true);
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = localizationsForLocale(locale);
      expect(error.localizedUserMessage(l10n), l10n.networkProblem);
      expect(error.localizedRecoverySuggestion(l10n), l10n.networkProblemRecovery);
      expect(program.localizedTitle(l10n), l10n.liveBroadcast);
      expect(program.localizedDescription(l10n), l10n.noEpg);
    }
    expect(error.technicalDetails, contains('technical detail'));
  });

  test('real program data and stored option values stay unchanged', () {
    final program = EpgInfo(
      programTitle: 'Original title',
      description: 'Original description',
      startTime: DateTime(2026, 1, 1),
      endTime: DateTime(2026, 1, 1, 1, 30),
    );
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = localizationsForLocale(locale);
      expect(program.localizedTitle(l10n), 'Original title');
      expect(program.localizedDescription(l10n), 'Original description');
      expect(filterLabel(l10n, 'All'), l10n.all);
      expect(filterLabel(l10n, 'TV'), 'TV');
      expect(filterLabel(l10n, 'Custom category'), 'Custom category');
      expect(categoryLabel(l10n, 'Sports'), l10n.categorySports);
      expect(reportFieldLabel(l10n, 'Country'), l10n.country);
      expect(feedbackTypeLabel(l10n, 'Bug'), l10n.bugReport);
    }
    expect(program.toJson()['programTitle'], 'Original title');
  });

  test('plural boundaries include Russian one, few and many', () {
    final en = localizationsForLocale(const Locale('en'));
    final ru = localizationsForLocale(const Locale('ru'));
    expect(en.playsCount(1), '1 play');
    expect(en.playsCount(2), '2 plays');
    expect(ru.playsCount(1), '1 воспроизведение');
    expect(ru.playsCount(2), '2 воспроизведения');
    expect(ru.playsCount(5), '5 воспроизведений');
    expect(ru.playsCount(21), '21 воспроизведение');
    expect(en.pinLockout(1), contains('1 second.'));
    expect(en.pinIncorrect(1), contains('1 attempt remaining.'));
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = localizationsForLocale(locale);
      for (final count in [0, 1, 2, 5, 11, 21]) {
        expect(l10n.pinLockout(count), isNotEmpty);
        expect(l10n.pinIncorrect(count), isNotEmpty);
        expect(l10n.minutesRemaining(count), isNotEmpty);
        expect(l10n.customRepositoriesCount(count), isNotEmpty);
        expect(l10n.parentalStatus(count, l10n.yes), isNotEmpty);
      }
    }
  });

  testWidgets('PIN default title follows a locale change on the same dialog', (tester) async {
    Widget app(Locale locale) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PinDialog(onSubmit: (_) async => false)),
    );
    await tester.pumpWidget(app(const Locale('en')));
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN'), findsOneWidget);
    await tester.pumpWidget(app(const Locale('zh')));
    await tester.pumpAndSettle();
    expect(find.text('输入 PIN'), findsOneWidget);
    expect(find.text('Enter PIN'), findsNothing);
  });

  testWidgets('localized filter labels emit the original option value', (tester) async {
    String? selected;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Builder(builder: (context) => FilterDropdown(
        value: 'All',
        items: const ['All', 'Working'],
        hint: context.l10n.status,
        icon: Icons.filter_list,
        labelBuilder: (value) => filterLabel(context.l10n, value),
        onChanged: (value) => selected = value,
      ))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('可用').last);
    await tester.pumpAndSettle();
    expect(selected, 'Working');
  });
}
