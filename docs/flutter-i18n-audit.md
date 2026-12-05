# Flutter i18n completion audit

Scope: production code in `flutter_app/lib`, against
`/home/hatch/workspace/codex/tvviewer-i18n-full-design.md`.

## Catalogs and presentation boundaries

- All five catalogs (`en`, `de`, `ru`, `lo`, `zh`) contain 518 message keys,
  up from 45. Each has the same message keys, metadata keys and placeholder
  names/types. All added messages have translations; unchanged international
  technical terms and established German words such as Radio and Ethernet are
  intentional.
- Screens, responsive home/player layouts, dialogs, SnackBars, tooltips,
  settings, consent, parental controls, contribution/feedback, EPG, repositories,
  maps, radio, statistics, diagnostics, help, log viewing and notification
  descriptions use gen_l10n messages. Share/report/issue prose is localized too.
- Counts, PIN timers/attempts, source numbers, scan progress, current values,
  error codes, report fields and other interpolations use typed placeholders.
  Russian plural rules include one/few/many/other; English and German messages
  use singular/plural where needed. Lao and Chinese use their other forms.
- Provider and player error state carries deferred messages, resolved in the
  presentation locale. Diagnostic and radio/statistics state also resolves at
  presentation time. The PIN countdown stores numeric state; its default title
  resolves in build. Technical error details remain separate from UI messages.
- EPG placeholders carry their kind separately from actual program data. UI
  resolves generated titles, descriptions and durations with its current locale.
  Legacy English model/error accessors remain for existing logging, serialization
  and tests; production UI uses the locale-taking presentation methods.
- Filters have a label builder. Stored filter/category values, parental blocking
  rules, feedback categories, GitHub labels and preference values remain stable.
  Application-owned fixed category and report-field controls map values to labels.
- Notification initialization receives the platform locale, with English fallback
  for unsupported languages. App locale changes refresh fallback media metadata.
  Android notification channel name/description are supplied on initialization;
  changing a previously persisted system channel during an active session has not
  been device-verified.
- Reliability percentages use locale-aware formatting. Diagnostic report creation
  times use locale-aware date/time formatting. Feedback report version is a
  placeholder populated from PackageInfo, falling back to the existing constant.
  No version declaration, package name, route, analytics ID or URL was changed.

## Remaining English classification

A second literal scan and review of screen/widget presentation sites found no
remaining application-owned hardcoded English prose. The remaining categories are:

| Category | Examples and reason retained |
| --- | --- |
| Examples | `*_example.dart`, `epg_examples.dart`, `firebase_services_examples.dart`; excluded from production migration. |
| Logs and technical errors | `logger.*`, stack traces, `technicalDetails`, exceptions used for classification and diagnostic logs, log file headers/body/file names. Log-viewer buttons and empty/failure states are localized. |
| Storage, protocols and identifiers | SharedPreferences/JSON/cache keys, sorting/filter sentinels, routes/menu dispatch values, analytics properties, HTTP headers/MIME, method channels, package/resource/font names and regular expressions. |
| URLs | Service and repository URLs, share links and sample URLs. Surrounding instructions and validation messages are localized. |
| Brands and system names | TV Viewer, GitHub, Flutter, Android, iOS, VLC, MX Player, MPV, Just Player, SDK. |
| Channel/program data | Returned channel names, countries, languages, genres, real program titles/descriptions, coordinate/normalization tables and `data/channel_descriptions.dart`. App-generated EPG placeholders are localized. |
| Standard units/quality labels | 4K/FHD/HD/SD, bps/Kbps/Mbps, B/KB/MB; these are technical notation, not English prose. |
| Compatibility accessors | Error/model legacy getters resolve English ARB for logs/serialization. All production UI sites use explicit current-locale methods. |

## Verification

Executed successfully:

```sh
python3 flutter_app/tool/check_i18n.py
git diff --check
```

The catalog checker rejects duplicate JSON keys, key/metadata mismatches, missing
translations, unbalanced/invalid ICU messages, missing other branches and
placeholder/type mismatches. Additional static inspection of Dart delimiters,
localization reference names, argument counts and enclosing const expressions
found no issues across 484 referenced localization members.

Added `flutter_app/test/l10n/localization_test.dart` for deferred error/EPG
presentation in all locales, preserving real data and internal values, Russian
plural boundaries, PIN default-title updates on locale change, and dropdown
selection returning the original value.

Not executed: `flutter gen-l10n`, `flutter analyze`, Flutter tests, builds,
multilingual visual/layout checks, or Android notification tests. This environment
has neither Flutter nor Dart (`flutter: command not found`); the configured network
proxy was unreachable, so an SDK could not be obtained. Static validation does not
substitute for these checks. In an SDK-equipped environment, run:

```sh
cd flutter_app
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
```

No commit or push was made.
