import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../services/parental_controls_service.dart';
import '../services/settings_service.dart';
import '../widgets/pin_dialog.dart';
import 'parental_settings_screen.dart';
import 'repo_management_screen.dart';

/// Settings screen with sections for stream, display, repositories,
/// privacy, parental controls, and about — matching the Windows app's
/// settings_dialog.py capabilities.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsService _settings = SettingsService.instance;

  // Current values (loaded async)
  double _streamTimeout = 10;
  double _requestTimeout = 10;
  String _themeMode = 'system';
  String _defaultGroupBy = 'category';
  bool _analyticsEnabled = false;
  bool _communityChannelSharingEnabled = false;
  bool _backgroundPlayback = false;
  String _appVersion = '';
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    await _settings.initialize();
    final streamTimeout = await _settings.getStreamTimeout();
    final requestTimeout = await _settings.getRequestTimeout();
    final themeMode = await _settings.getThemeMode();
    final groupBy = await _settings.getDefaultGroupBy();
    final analytics = await _settings.getAnalyticsEnabled();
    final communityChannelSharing =
        await _settings.getCommunityChannelSharingEnabled();
    final backgroundPlayback = await _settings.getBackgroundPlayback();

    String version = '';
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version} (${info.buildNumber})';
    } catch (_) {
      version = '2.6.4';
    }

    if (mounted) {
      setState(() {
        _streamTimeout = streamTimeout.toDouble();
        _requestTimeout = requestTimeout.toDouble();
        _themeMode = themeMode;
        _defaultGroupBy = groupBy;
        _analyticsEnabled = analytics;
        _communityChannelSharingEnabled = communityChannelSharing;
        _backgroundPlayback = backgroundPlayback;
        _appVersion = version;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.settings),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                // ── Stream Settings ─────────────────────────────
                _buildSectionHeader(context, AppLocalizations.of(context)!.streamSettings, Icons.stream),
                _buildSliderTile(
                  context,
                  title: context.l10n.streamCheckTimeout,
                  subtitle: context.l10n.secondsShort(_streamTimeout.round()),
                  value: _streamTimeout,
                  min: 3,
                  max: 30,
                  onChanged: (v) {
                    setState(() => _streamTimeout = v);
                    _settings.setStreamTimeout(v.round());
                  },
                ),
                _buildSliderTile(
                  context,
                  title: context.l10n.requestTimeout,
                  subtitle: context.l10n.secondsShort(_requestTimeout.round()),
                  value: _requestTimeout,
                  min: 3,
                  max: 30,
                  onChanged: (v) {
                    setState(() => _requestTimeout = v);
                    _settings.setRequestTimeout(v.round());
                  },
                ),
                SwitchListTile(
                  title: Text(context.l10n.backgroundPlayback),
                  subtitle: Text(context.l10n.backgroundPlaybackDescription),
                  value: _backgroundPlayback,
                  onChanged: (v) {
                    setState(() => _backgroundPlayback = v);
                    _settings.setBackgroundPlayback(v);
                  },
                ),
                const Divider(),

                // ── Display ─────────────────────────────────────
                _buildSectionHeader(context, AppLocalizations.of(context)!.displaySettings, Icons.palette),
                ListTile(
                  title: Text(context.l10n.theme),
                  subtitle: Text(_themeModeLabel(_themeMode)),
                  trailing: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'light', icon: Icon(Icons.light_mode, size: 18)),
                      ButtonSegment(value: 'system', icon: Icon(Icons.settings_suggest, size: 18)),
                      ButtonSegment(value: 'dark', icon: Icon(Icons.dark_mode, size: 18)),
                    ],
                    selected: {_themeMode},
                    onSelectionChanged: (selection) {
                      setState(() => _themeMode = selection.first);
                      _settings.setThemeMode(selection.first);
                    },
                    showSelectedIcon: false,
                    style: ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                ListTile(
                  title: Text(context.l10n.defaultGroupBy),
                  subtitle: Text(_defaultGroupBy == 'category' ? context.l10n.category : context.l10n.country),
                  trailing: DropdownButton<String>(
                    value: _defaultGroupBy,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(value: 'category', child: Text(context.l10n.category)),
                      DropdownMenuItem(value: 'country', child: Text(context.l10n.country)),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _defaultGroupBy = v);
                        _settings.setDefaultGroupBy(v);
                      }
                    },
                  ),
                ),
                const Divider(),

                // ── Repositories ────────────────────────────────
                _buildSectionHeader(context, AppLocalizations.of(context)!.repositories, Icons.list_alt),
                ListTile(
                  title: Text(AppLocalizations.of(context)!.manageRepositories),
                  subtitle: Text(AppLocalizations.of(context)!.manageRepositoriesDescription),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const RepoManagementScreen(),
                      ),
                    );
                  },
                ),
                const Divider(),

                // ── Privacy ─────────────────────────────────────
                _buildSectionHeader(context, AppLocalizations.of(context)!.privacy, Icons.shield),
                SwitchListTile(
                  title: Text(context.l10n.analyticsTelemetry),
                  subtitle: Text(
                    context.l10n.analyticsDescription,
                  ),
                  value: _analyticsEnabled,
                  onChanged: (v) {
                    setState(() => _analyticsEnabled = v);
                    _settings.setAnalyticsEnabled(v);
                  },
                ),
                SwitchListTile(
                  title: Text(context.l10n.shareCommunityData),
                  subtitle: Text(
                    context.l10n.communityDataDescription,
                  ),
                  value: _communityChannelSharingEnabled,
                  onChanged: (v) {
                    setState(() => _communityChannelSharingEnabled = v);
                    _settings.setCommunityChannelSharingEnabled(v);
                  },
                ),
                ListTile(
                  title: Text(AppLocalizations.of(context)!.privacyPolicy),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () {
                    launchUrl(
                      Uri.parse(
                        'https://github.com/tv-viewer-app/tv_viewer/blob/master/PRIVACY_POLICY.md',
                      ),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                ),
                const Divider(),

                // ── Parental Controls ───────────────────────────
                _buildSectionHeader(context, AppLocalizations.of(context)!.parentalControls, Icons.lock),
                ListTile(
                  title: Text(AppLocalizations.of(context)!.parentalControls),
                  subtitle: Text(AppLocalizations.of(context)!.parentalControlsDescription),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openParentalSettings,
                ),
                const Divider(),

                // ── About ───────────────────────────────────────
                _buildSectionHeader(context, AppLocalizations.of(context)!.about, Icons.info_outline),
                ListTile(
                  title: Text(AppLocalizations.of(context)!.version),
                  subtitle: Text(_appVersion),
                ),
                ListTile(
                  leading: const Icon(Icons.system_update, size: 20),
                  title: Text(AppLocalizations.of(context)!.getUpdates),
                  subtitle: Text(
                    AppLocalizations.of(context)!.getUpdatesDescription,
                  ),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () {
                    launchUrl(
                      Uri.parse(
                        'https://github.com/tv-viewer-app/tv_viewer/releases',
                      ),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                ),
                ListTile(
                  title: Text(AppLocalizations.of(context)!.openSourceLicenses),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    showLicensePage(
                      context: context,
                      applicationName: 'TV Viewer',
                      applicationVersion: _appVersion,
                    );
                  },
                ),
                ListTile(
                  title: const Text('GitHub'),
                  subtitle: Text(AppLocalizations.of(context)!.sourceCodeDescription),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () {
                    launchUrl(
                      Uri.parse('https://github.com/tv-viewer-app/tv_viewer'),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title, IconData icon) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colorScheme.primary),
          const SizedBox(width: 8),
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
          ),
        ],
      ),
    );
  }

  Future<void> _openParentalSettings() async {
    final parentalService = ParentalControlsService.instance;

    if (parentalService.hasPin && parentalService.enabled) {
      final verified = await PinDialog.show(
        context,
        title: context.l10n.enterPin,
        subtitle: context.l10n.parentalSettingsPinHint,
        onSubmit: (pin) async => parentalService.verifyPin(pin),
      );
      if (!verified || !mounted) return;
    }

    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const ParentalSettingsScreen(),
      ),
    );
  }

  Widget _buildSliderTile(
    BuildContext context, {
    required String title,
    required String subtitle,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return ListTile(
      title: Text(title),
      subtitle: Row(
        children: [
          Text(context.l10n.secondsShort(min.round())),
          Expanded(
            child: Slider(
              value: value,
              min: min,
              max: max,
              divisions: (max - min).round(),
              label: context.l10n.secondsShort(value.round()),
              onChanged: onChanged,
            ),
          ),
          Text(context.l10n.secondsShort(max.round())),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              subtitle,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _themeModeLabel(String mode) {
    switch (mode) {
      case 'dark':
        return context.l10n.themeDark;
      case 'light':
        return context.l10n.themeLight;
      default:
        return context.l10n.themeSystem;
    }
  }
}
