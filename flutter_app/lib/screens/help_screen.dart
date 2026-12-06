import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:package_info_plus/package_info_plus.dart' show PackageInfo;
import 'package:share_plus/share_plus.dart';

import '../utils/error_handler.dart';
import '../l10n/l10n.dart';
import '../providers/channel_provider.dart';
import '../services/onboarding_service.dart';
import '../services/feedback_service.dart';
import '../services/parental_controls_service.dart';
import '../utils/logger_service.dart';

class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  LocalizedMessage _appVersionText = (l10n) => l10n.loading;
  String get _appVersion => _appVersionText(context.l10n);
  bool _isLoadingLogs = false;

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
  }

  Future<void> _loadAppVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _appVersionText = (l10n) => '${packageInfo.version} (${packageInfo.buildNumber})';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _appVersionText = (l10n) => '2.26.0+146'; // Fallback to hardcoded version
      });
    }
  }

  Future<void> _launchEmail() async {
    final Uri issuesUri = Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: ['tv-viewer-app', 'tv_viewer', 'issues', 'new'],
      queryParameters: {
        'template': 'bug_report.yml',
        'title': context.l10n.supportRequest((_appVersion).toString()),
      },
    );

    try {
      if (await canLaunchUrl(issuesUri)) {
        await launchUrl(issuesUri, mode: LaunchMode.externalApplication);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.l10n.githubOpenFailed),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.somethingWentWrong),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _exportLogs() async {
    setState(() {
      _isLoadingLogs = true;
    });

    try {
      logger.info('User requested log export');
      
      // Export logs using LoggerService
      final exportedFile = await LoggerService.instance.exportLogs();
      
      if (exportedFile != null && mounted) {
        // Share the log file
        await Share.shareXFiles(
          [XFile(exportedFile.path)],
          subject: context.l10n.appLogsShareSubject,
          text: context.l10n.appLogsShareText,
        );
        
        logger.info('Logs exported and shared successfully');
        
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.l10n.logsExported),
              backgroundColor: Colors.green,
            ),
          );
        }
      } else if (mounted) {
        logger.warning('No logs available to export');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.noLogsToExport),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e, stackTrace) {
      logger.error('Failed to export logs', e, stackTrace);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.logsExportFailed(ErrorHandler.handle(e).localizedUserMessage(context.l10n))),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingLogs = false;
        });
      }
    }
  }

  Future<void> _resetOnboarding() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.resetOnboarding),
        content: Text(
          context.l10n.resetOnboardingConfirm,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.reset),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await OnboardingService.resetOnboarding();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.onboardingReset),
            duration: Duration(seconds: 3),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.helpSupport),
        centerTitle: true,
      ),
      body: SafeArea(
        // Avoid having the last items (Export Logs, Legal, etc.) hidden
        // behind the Android navigation bar / gesture handle (#208).
        top: false,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
          // FAQ Section
          _buildSectionHeader(context.l10n.faq),
          _buildFaqItem(
            question: context.l10n.faqAddChannelsQuestion,
            answer:
                context.l10n.faqAddChannelsAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqUnavailableQuestion,
            answer:
                context.l10n.faqUnavailableAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqFavoritesQuestion,
            answer:
                context.l10n.faqFavoritesAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqExternalQuestion,
            answer:
                context.l10n.faqExternalAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqFilterQuestion,
            answer:
                context.l10n.faqFilterAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqPipQuestion,
            answer:
                context.l10n.faqPipAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqNetworkQuestion,
            answer:
                context.l10n.faqNetworkAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqExportQuestion,
            answer:
                context.l10n.faqExportAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqBufferingQuestion,
            answer:
                context.l10n.faqBufferingAnswer,
          ),
          _buildFaqItem(
            question: context.l10n.faqReportQuestion,
            answer:
                context.l10n.faqReportAnswer,
          ),

          const SizedBox(height: 16),

          // Troubleshooting Section
          _buildSectionHeader(context.l10n.troubleshooting),
          _buildTroubleshootingItem(
            icon: Icons.wifi_off,
            title: context.l10n.noInternetConnection,
            description:
                context.l10n.troubleshootNetwork,
          ),
          _buildTroubleshootingItem(
            icon: Icons.play_circle_outline,
            title: context.l10n.videoWontPlay,
            description:
                context.l10n.troubleshootPlayback,
          ),
          _buildTroubleshootingItem(
            icon: Icons.slow_motion_video,
            title: context.l10n.poorVideoQuality,
            description:
                context.l10n.troubleshootQuality,
          ),
          _buildTroubleshootingItem(
            icon: Icons.sync_problem,
            title: context.l10n.scanTakingTooLong,
            description:
                context.l10n.troubleshootScan,
          ),
          _buildTroubleshootingItem(
            icon: Icons.error_outline,
            title: context.l10n.appCrashes,
            description:
                context.l10n.troubleshootCrashes,
          ),

          const SizedBox(height: 16),

          // Support & Info Section
          _buildSectionHeader(context.l10n.supportInformation),
          ListTile(
            leading: Icon(
              Icons.feedback_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(context.l10n.sendFeedback),
            subtitle: Text(context.l10n.feedbackDescription),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => FeedbackService.showFeedbackDialog(context),
          ),
          ListTile(
            leading: Icon(
              Icons.star_outline,
              color: Colors.amber,
            ),
            title: Text(context.l10n.rateApp),
            subtitle: Text(context.l10n.ratePlayStore),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => FeedbackService.openAppStore(),
          ),
          ListTile(
            leading: Icon(
              Icons.email_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(context.l10n.contactSupport),
            subtitle: Text(context.l10n.emailSupport),
            trailing: const Icon(Icons.chevron_right),
            onTap: _launchEmail,
          ),
          ListTile(
            leading: Icon(
              Icons.file_download_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(context.l10n.exportLogs),
            subtitle: Text(context.l10n.shareLogsSupport),
            trailing: _isLoadingLogs
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _isLoadingLogs ? null : _exportLogs,
          ),
          ListTile(
            leading: Icon(
              Icons.refresh,
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(context.l10n.resetOnboarding),
            subtitle: Text(context.l10n.showWelcomeTooltips),
            trailing: const Icon(Icons.chevron_right),
            onTap: _resetOnboarding,
          ),
          ListTile(
            leading: Icon(
              Icons.info_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(context.l10n.appVersion),
            subtitle: Text(_appVersion),
          ),

          const SizedBox(height: 16),

          // Support the Developer Section
          _buildSectionHeader(context.l10n.supportDeveloper),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Card(
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              color: Colors.amber.shade50,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      '🍺',
                      style: const TextStyle(fontSize: 40),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      context.l10n.buyDeveloperBeer,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.amber.shade900,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () async {
                          try {
                            await launchUrl(
                              Uri.parse('https://ko-fi.com/tvviewerapp'),
                              mode: LaunchMode.externalApplication,
                            );
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(context.l10n.linkOpenFailed),
                                ),
                              );
                            }
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amber.shade600,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 2,
                          textStyle: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        child: Text(context.l10n.buyBeer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Request Channels Section
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.blue.shade700, width: 1),
            ),
            color: Colors.blue.shade900.withOpacity(0.3),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const Icon(Icons.live_tv, size: 36, color: Colors.lightBlueAccent),
                  const SizedBox(height: 10),
                  Text(
                    context.l10n.missingCountryChannels,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          await launchUrl(
                            Uri.parse('https://github.com/tv-viewer-app/tv_viewer/issues/new?template=channel_request.yml'),
                            mode: LaunchMode.externalApplication,
                          );
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(context.l10n.linkOpenFailed)),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(context.l10n.requestChannels),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.lightBlueAccent,
                        side: const BorderSide(color: Colors.lightBlueAccent),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.l10n.requestChannelsDescription,
                    style: TextStyle(fontSize: 12, color: Colors.white38),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Legal Section
          _buildSectionHeader(context.l10n.legal),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              context.l10n.legalDescription,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withOpacity(0.6),
                    height: 1.5,
                  ),
            ),
          ),

          const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.primary,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildFaqItem({
    required String question,
    required String answer,
  }) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: ExpansionTile(
        title: Text(
          question,
          style: const TextStyle(
            fontWeight: FontWeight.w500,
            fontSize: 15,
          ),
        ),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        children: [
          Text(
            answer,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.8),
              height: 1.6,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTroubleshootingItem({
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            color: Theme.of(context).colorScheme.onSecondaryContainer,
            size: 28,
          ),
        ),
        title: Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 15,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            description,
            style: TextStyle(
              height: 1.5,
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
            ),
          ),
        ),
      ),
    );
  }
}
