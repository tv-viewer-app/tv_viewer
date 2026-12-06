import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../utils/error_handler.dart';
import '../l10n/l10n.dart';
import '../utils/logger_service.dart';

/// Screen to view and manage application logs
class LogViewerScreen extends StatefulWidget {
  const LogViewerScreen({super.key});

  @override
  State<LogViewerScreen> createState() => _LogViewerScreenState();
}

class _LogViewerScreenState extends State<LogViewerScreen> {
  String _logs = '';
  bool _loadFailed = false;
  bool _isLoading = true;
  String _logSize = '';
  int _logFileCount = 0;
  LogLevel _selectedLevel = LogLevel.debug;
  
  @override
  void initState() {
    super.initState();
    _loadLogs();
  }
  
  Future<void> _loadLogs() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    
    try {
      final logs = await logger.getLogsAsString(maxLines: 500);
      final size = await logger.getFormattedLogSize();
      final files = await logger.getAllLogFiles();
      
      if (!mounted) return;
      setState(() {
        _logs = logs;
        _loadFailed = false;
        _logSize = size;
        _logFileCount = files.length;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _logs = '';
        _loadFailed = true;
        _isLoading = false;
      });
    }
  }
  
  Future<void> _exportLogs() async {
    try {
      final file = await logger.exportLogs();
      
      if (!mounted) return;
      if (file != null) {
        // Share the exported file
        await Share.shareXFiles(
          [XFile(file.path)],
          subject: context.l10n.logsShareSubject,
          text: context.l10n.logsShareText,
        );
        
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.logsExported)),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.noLogsToExport)),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.exportFailed(ErrorHandler.handle(e).localizedUserMessage(context.l10n)))),
        );
      }
    }
  }
  
  Future<void> _copyLogs() async {
    await Clipboard.setData(ClipboardData(text: _logs));
    
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.logsCopied)),
      );
    }
  }
  
  Future<void> _clearLogs() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.clearLogs),
        content: Text(context.l10n.clearLogsConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.clear, style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    
    if (confirmed == true) {
      await logger.clearLogs();
      await _loadLogs();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.logsCleared)),
        );
      }
    }
  }
  
  Future<void> _changeLogLevel(LogLevel level) async {
    logger.setMinLogLevel(level);
    setState(() => _selectedLevel = level);
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.logLevelChanged(switch (level) { LogLevel.debug => context.l10n.logDebug, LogLevel.info => context.l10n.logInfo, LogLevel.warning => context.l10n.logWarning, LogLevel.error => context.l10n.logError }))),
    );
  }
  
  @override
  Widget build(BuildContext context) {
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.applicationLogs),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.l10n.refresh,
            onPressed: _loadLogs,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              switch (value) {
                case 'export':
                  _exportLogs();
                  break;
                case 'copy':
                  _copyLogs();
                  break;
                case 'clear':
                  _clearLogs();
                  break;
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'export',
                child: Row(
                  children: [
                    Icon(Icons.share),
                    SizedBox(width: 8),
                    Text(context.l10n.exportLogs),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'copy',
                child: Row(
                  children: [
                    Icon(Icons.copy),
                    SizedBox(width: 8),
                    Text(context.l10n.copyToClipboard),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'clear',
                child: Row(
                  children: [
                    Icon(Icons.delete, color: Colors.red),
                    SizedBox(width: 8),
                    Text(context.l10n.clearAllLogs, style: TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Log info card
          Card(
            margin: EdgeInsets.all(isLandscape ? 8 : 12),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
                width: 1,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.all(isLandscape ? 12 : 20),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildInfoItem(
                        Icons.description,
                        context.l10n.files,
                        '$_logFileCount',
                        compact: isLandscape,
                      ),
                      _buildInfoItem(
                        Icons.storage,
                        context.l10n.size,
                        _logSize,
                        compact: isLandscape,
                      ),
                      _buildInfoItem(
                        Icons.text_snippet,
                        context.l10n.lines,
                        '${_logs.split('\n').length}',
                        compact: isLandscape,
                      ),
                    ],
                  ),
                  SizedBox(height: isLandscape ? 8 : 20),
                  // Log level selector
                  Row(
                    children: [
                      Text(
                        context.l10n.logLevel,
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SegmentedButton<LogLevel>(
                          segments: [
                            ButtonSegment(
                              value: LogLevel.debug,
                              label: Text(context.l10n.logDebug),
                              icon: Icon(Icons.bug_report, size: 16),
                            ),
                            ButtonSegment(
                              value: LogLevel.info,
                              label: Text(context.l10n.logInfo),
                              icon: Icon(Icons.info, size: 16),
                            ),
                            ButtonSegment(
                              value: LogLevel.warning,
                              label: Text(context.l10n.logWarning),
                              icon: Icon(Icons.warning, size: 16),
                            ),
                            ButtonSegment(
                              value: LogLevel.error,
                              label: Text(context.l10n.logError),
                              icon: Icon(Icons.error, size: 16),
                            ),
                          ],
                          selected: {_selectedLevel},
                          onSelectionChanged: (Set<LogLevel> newSelection) {
                            _changeLogLevel(newSelection.first);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          
          // Logs viewer
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : Container(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                        width: 1,
                      ),
                    ),
                    child: _logs.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.article_outlined,
                                  size: 64,
                                  color: Colors.white.withOpacity(0.3),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  (_loadFailed ? context.l10n.logsReadFailed(context.l10n.unexpectedError) : context.l10n.noLogs),
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: SelectableText(
                              _logs,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: Colors.greenAccent,
                                height: 1.5,
                              ),
                            ),
                          ),
                  ),
          ),
          
          // Action buttons
          Padding(
            padding: EdgeInsets.all(isLandscape ? 4 : 8),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _exportLogs,
                    icon: Icon(Icons.share, size: isLandscape ? 16 : null),
                    label: Text(context.l10n.export, style: TextStyle(fontSize: isLandscape ? 12 : null)),
                    style: isLandscape ? OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    ) : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _copyLogs,
                    icon: Icon(Icons.copy, size: isLandscape ? 16 : null),
                    label: Text(context.l10n.copy, style: TextStyle(fontSize: isLandscape ? 12 : null)),
                    style: isLandscape ? OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    ) : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _clearLogs,
                    icon: Icon(Icons.delete, size: isLandscape ? 16 : null),
                    label: Text(context.l10n.clear, style: TextStyle(fontSize: isLandscape ? 12 : null)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                      padding: isLandscape ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4) : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
  
  Widget _buildInfoItem(IconData icon, String label, String value, {bool compact = false}) {
    return Column(
      children: [
        Container(
          padding: EdgeInsets.all(compact ? 6 : 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            size: compact ? 18 : 24,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        ),
        SizedBox(height: compact ? 4 : 8),
        Text(
          value,
          style: TextStyle(
            fontSize: compact ? 13 : 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: compact ? 10 : 12,
            color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
          ),
        ),
      ],
    );
  }
}
