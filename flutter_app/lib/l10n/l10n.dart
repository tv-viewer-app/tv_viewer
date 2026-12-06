import 'package:flutter/widgets.dart';
import 'generated/app_localizations.dart';

export 'generated/app_localizations.dart';

extension LocalizedContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this)!;
}

/// A message resolved when presented, so stored states follow locale changes.
typedef LocalizedMessage = String Function(AppLocalizations l10n);

/// English diagnostics for logs and legacy data APIs; UI passes its locale.
AppLocalizations get englishLocalizations =>
    lookupAppLocalizations(const Locale('en'));

/// Only app-owned option labels are mapped; external channel data stays data.
String filterLabel(AppLocalizations l10n, String value) => switch (value) {
  'All' => l10n.all,
  'Radio' => l10n.radio,
  'Working' => l10n.working,
  'Failed' => l10n.failed,
  'Unchecked' => l10n.unchecked,
  _ => value,
};

String reportFieldLabel(AppLocalizations l10n, String value) => switch (value) {
  'Country' => l10n.country,
  'Category' => l10n.category,
  'Name' => l10n.name,
  'Language' => l10n.language,
  'Other' => l10n.other,
  _ => value,
};

String feedbackTypeLabel(AppLocalizations l10n, String value) => switch (value) {
  'Bug' => l10n.bugReport,
  'Feature Request' => l10n.featureRequest,
  _ => l10n.generalFeedback,
};

String categoryLabel(AppLocalizations l10n, String value) => switch (value) {
  'Sports' => l10n.categorySports,
  'Movies' => l10n.categoryMovies,
  'News' => l10n.categoryNews,
  'Adult' => l10n.categoryAdult,
  'Entertainment' => l10n.categoryEntertainment,
  'Music' => l10n.categoryMusic,
  'Religious' => l10n.categoryReligious,
  'Kids' => l10n.categoryKids,
  'Documentary' => l10n.categoryDocumentary,
  'Lifestyle' => l10n.categoryLifestyle,
  'Comedy' => l10n.categoryComedy,
  'Drama' => l10n.categoryDrama,
  'Horror' => l10n.categoryHorror,
  'Animation' => l10n.categoryAnimation,
  'Reality' => l10n.categoryReality,
  'Science' => l10n.categoryScience,
  'Gaming' => l10n.categoryGaming,
  'Education' => l10n.categoryEducation,
  'Weather' => l10n.categoryWeather,
  'General' => l10n.categoryGeneral,
  'Other' => l10n.other,
  _ => value,
};

AppLocalizations localizationsForLocale(Locale locale) {
  final supported = AppLocalizations.supportedLocales.firstWhere(
    (candidate) => candidate.languageCode == locale.languageCode,
    orElse: () => const Locale('en'),
  );
  return lookupAppLocalizations(supported);
}
