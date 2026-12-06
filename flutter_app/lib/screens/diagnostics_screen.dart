import 'dart:io';

import 'package:intl/intl.dart';
import 'package:flutter/material.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;

import '../utils/error_handler.dart';
import '../l10n/l10n.dart';

/// BL-024: Diagnostics screen with device info, network status, and stream tester
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  // Device info
  LocalizedMessage _deviceModelText = (l10n) => l10n.loading;
  String get _deviceModel => _deviceModelText(context.l10n);
  LocalizedMessage _osVersionText = (l10n) => l10n.loading;
  String get _osVersion => _osVersionText(context.l10n);
  LocalizedMessage _screenSizeText = (l10n) => l10n.loading;
  String get _screenSize => _screenSizeText(context.l10n);
  LocalizedMessage _appVersionText = (l10n) => l10n.loading;
  String get _appVersion => _appVersionText(context.l10n);
  
  // Network info
  LocalizedMessage _connectionTypeText = (l10n) => l10n.checking;
  String get _connectionType => _connectionTypeText(context.l10n);
  LocalizedMessage _connectionStatusText = (l10n) => l10n.unknown;
  String get _connectionStatus => _connectionStatusText(context.l10n);
  
  // Stream tester
  final TextEditingController _urlController = TextEditingController();
  LocalizedMessage _testResultText = (_) => '';
  String get _testResult => _testResultText(context.l10n);
  bool _isTesting = false;
  
  @override
  void initState() {
    super.initState();
    _loadDeviceInfo();
    _checkNetworkStatus();
    _listenToConnectivityChanges();
  }
  
  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }
  
  /// Load device information
  Future<void> _loadDeviceInfo() async {
    try {
      final deviceInfo = DeviceInfoPlugin();
      final packageInfo = await PackageInfo.fromPlatform();
      
      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;
        if (!mounted) return;
        setState(() {
          _deviceModelText = (l10n) => '${androidInfo.manufacturer} ${androidInfo.model}';
          _osVersionText = (l10n) => 'Android ${androidInfo.version.release} (SDK ${androidInfo.version.sdkInt})';
          _appVersionText = (l10n) => '${packageInfo.version} (${packageInfo.buildNumber})';
        });
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo;
        if (!mounted) return;
        setState(() {
          _deviceModelText = (l10n) => '${iosInfo.name} ${iosInfo.model}';
          _osVersionText = (l10n) => 'iOS ${iosInfo.systemVersion}';
          _appVersionText = (l10n) => '${packageInfo.version} (${packageInfo.buildNumber})';
        });
      }
      
      // Get screen size
      if (!mounted) return;
      final size = MediaQuery.of(context).size;
      final dpr = MediaQuery.of(context).devicePixelRatio;
      setState(() {
        _screenSizeText = (l10n) => l10n.physicalScreenSize(size.width.toInt(), size.height.toInt(), (size.width * dpr).toInt(), (size.height * dpr).toInt());
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deviceModelText = (l10n) => l10n.deviceInfoError;
        _osVersionText = (l10n) => l10n.deviceInfoError;
      });
    }
  }
  
  /// Check network status
  Future<void> _checkNetworkStatus() async {
    try {
      final connectivityResults = await Connectivity().checkConnectivity();
      if (connectivityResults.isNotEmpty) {
        _updateConnectionType(connectivityResults.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connectionTypeText = (l10n) => l10n.errorDetail(ErrorHandler.handle(e).localizedUserMessage(l10n));
      });
    }
  }
  
  /// Listen to connectivity changes
  void _listenToConnectivityChanges() {
    Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
      if (results.isNotEmpty) {
        _updateConnectionType(results.first);
      }
    });
  }
  
  void _updateConnectionType(ConnectivityResult result) {
    if (!mounted) return;
    setState(() {
      switch (result) {
        case ConnectivityResult.wifi:
          _connectionTypeText = (l10n) => l10n.wifi;
          _connectionStatusText = (l10n) => l10n.connected;
          break;
        case ConnectivityResult.mobile:
          _connectionTypeText = (l10n) => l10n.mobileData;
          _connectionStatusText = (l10n) => l10n.connected;
          break;
        case ConnectivityResult.ethernet:
          _connectionTypeText = (l10n) => l10n.ethernet;
          _connectionStatusText = (l10n) => l10n.connected;
          break;
        case ConnectivityResult.none:
          _connectionTypeText = (l10n) => l10n.noConnection;
          _connectionStatusText = (l10n) => l10n.disconnected;
          break;
        default:
          _connectionTypeText = (l10n) => l10n.unknown;
          _connectionStatusText = (l10n) => l10n.unknown;
      }
    });
  }
  
  /// Test stream URL
  Future<void> _testStreamUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _testResultText = (l10n) => l10n.enterUrl;
      });
      return;
    }
    
    setState(() {
      _isTesting = true;
      _testResultText = (l10n) => l10n.testingUrl;
    });
    
    try {
      final stopwatch = Stopwatch()..start();
      
      // Try HEAD request first
      final response = await http.head(
        Uri.parse(url),
        headers: {'User-Agent': 'TV Viewer/$_appVersion'},
      ).timeout(const Duration(seconds: 10));
      
      stopwatch.stop();
      final responseTime = stopwatch.elapsedMilliseconds;
      
      if (!mounted) return;
      setState(() {
        _testResultText = (l10n) => l10n.streamTestSuccess(response.statusCode, responseTime, (response.headers['content-type'] ?? l10n.unknown).toString(), (response.headers['content-length'] ?? l10n.unknown).toString());
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testResultText = (l10n) => l10n.streamTestFailed(ErrorHandler.handle(e).localizedUserMessage(l10n));
      });
    } finally {
      if (mounted) {
        setState(() {
          _isTesting = false;
        });
      }
    }
  }
  
  /// Generate diagnostic report
  String _generateReport() {
    final buffer = StringBuffer();
    buffer.writeln(context.l10n.reportHeading);
    buffer.writeln(context.l10n.reportGenerated(DateFormat.yMd(context.l10n.localeName).add_jm().format(DateTime.now())));
    buffer.writeln('');
    buffer.writeln(context.l10n.reportDeviceHeading);
    buffer.writeln(context.l10n.reportModel((_deviceModel).toString()));
    buffer.writeln(context.l10n.reportOs((_osVersion).toString()));
    buffer.writeln(context.l10n.reportScreen((_screenSize).toString()));
    buffer.writeln(context.l10n.reportAppVersion((_appVersion).toString()));
    buffer.writeln('');
    buffer.writeln(context.l10n.reportNetworkHeading);
    buffer.writeln(context.l10n.reportConnectionType((_connectionType).toString()));
    buffer.writeln(context.l10n.reportStatus((_connectionStatus).toString()));
    buffer.writeln('');
    if (_testResult.isNotEmpty) {
      buffer.writeln(context.l10n.reportStreamHeading);
      buffer.writeln(context.l10n.reportUrl((_urlController.text).toString()));
      buffer.writeln(_testResult);
      buffer.writeln('');
    }
    buffer.writeln(context.l10n.reportEnd);
    return buffer.toString();
  }
  
  /// Export diagnostic report
  void _exportReport() {
    final report = _generateReport();
    Share.share(
      report,
      subject: context.l10n.diagnosticReport,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.diagnostics),
        actions: [
          IconButton(
            icon: const Icon(Icons.share),
            tooltip: context.l10n.exportReport,
            onPressed: _exportReport,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadDeviceInfo();
          await _checkNetworkStatus();
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Device Information Section
            _buildSectionCard(
              title: context.l10n.deviceInformation,
              icon: Icons.phone_android,
              children: [
                _buildInfoRow(context.l10n.deviceModel, _deviceModel),
                _buildInfoRow(context.l10n.osVersion, _osVersion),
                _buildInfoRow(context.l10n.screenSize, _screenSize),
                _buildInfoRow(context.l10n.appVersion, _appVersion),
              ],
            ),
            
            const SizedBox(height: 16),
            
            // Network Status Section
            _buildSectionCard(
              title: context.l10n.networkStatus,
              icon: Icons.wifi,
              children: [
                _buildInfoRow(context.l10n.connectionType, _connectionType),
                _buildInfoRow(context.l10n.status, _connectionStatus),
                const SizedBox(height: 8),
                ElevatedButton.icon(
                  onPressed: _checkNetworkStatus,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.refreshNetworkStatus),
                ),
              ],
            ),
            
            const SizedBox(height: 16),
            
            // Stream URL Tester Section
            _buildSectionCard(
              title: context.l10n.streamUrlTester,
              icon: Icons.link,
              children: [
                TextField(
                  controller: _urlController,
                  decoration: InputDecoration(
                    labelText: context.l10n.streamUrl,
                    hintText: context.l10n.streamUrlHint,
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: _isTesting ? null : _testStreamUrl,
                  icon: _isTesting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: Text(_isTesting ? context.l10n.testing : context.l10n.testStream),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
                if (_testResult.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _testResult.startsWith('✓')
                          ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.3)
                          : Theme.of(context).colorScheme.errorContainer.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _testResult.startsWith('✓')
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error,
                        width: 2,
                      ),
                    ),
                    child: SelectableText(
                      _testResult,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        height: 1.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            
            const SizedBox(height: 24),
            
            // Export Button
            OutlinedButton.icon(
              onPressed: _exportReport,
              icon: const Icon(Icons.file_download),
              label: Text(context.l10n.exportFullReport),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    icon,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            ...children,
          ],
        ),
      ),
    );
  }
  
  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.of(context).orientation == Orientation.landscape
                ? 160.0
                : 120.0,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
