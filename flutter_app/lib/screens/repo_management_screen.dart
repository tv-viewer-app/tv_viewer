import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/settings_service.dart';
import '../services/m3u_service.dart';

/// Screen for managing M3U repository URLs.
///
/// Allows users to add, remove, and reset channel source URLs.
/// Stores custom repos in SharedPreferences via SettingsService.
class RepoManagementScreen extends StatefulWidget {
  const RepoManagementScreen({super.key});

  @override
  State<RepoManagementScreen> createState() => _RepoManagementScreenState();
}

class _RepoManagementScreenState extends State<RepoManagementScreen> {
  final SettingsService _settings = SettingsService.instance;
  List<String> _repos = [];
  bool _isLoading = true;
  bool _isCustom = false;

  @override
  void initState() {
    super.initState();
    _loadRepos();
  }

  Future<void> _loadRepos() async {
    await _settings.initialize();
    final custom = await _settings.getCustomRepos();
    if (mounted) {
      setState(() {
        if (custom != null) {
          _repos = List<String>.from(custom);
          _isCustom = true;
        } else {
          _repos = List<String>.from(M3UService.defaultRepositories);
          _isCustom = false;
        }
        _isLoading = false;
      });
    }
  }

  Future<void> _saveRepos() async {
    await _settings.setCustomRepos(_repos);
    setState(() => _isCustom = true);
  }

  Future<void> _resetToDefaults() async {
    await _settings.clearCustomRepos();
    if (mounted) {
      setState(() {
        _repos = List<String>.from(M3UService.defaultRepositories);
        _isCustom = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.repositoriesReset)),
      );
    }
  }

  Future<void> _addRepo() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.addRepository),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: 'https://example.com/playlist.m3u',
            labelText: context.l10n.repositoryUrl,
            prefixIcon: Icon(Icons.link),
          ),
          keyboardType: TextInputType.url,
          autofocus: true,
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(context.l10n.add),
          ),
        ],
      ),
    );

    if (result != null && result.trim().isNotEmpty) {
      final url = result.trim();
      final validationError = _validateUrl(url);
      if (validationError != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(validationError)),
          );
        }
        return;
      }
      if (_repos.contains(url)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.repositoryExists)),
          );
        }
        return;
      }
      setState(() => _repos.add(url));
      await _saveRepos();
    }
  }

  /// Validate URL format. Returns error message or null if valid.
  String? _validateUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      return context.l10n.invalidUrlFormat;
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return context.l10n.urlSchemeRequired;
    }
    if (uri.host.isEmpty) {
      return context.l10n.urlHostRequired;
    }
    return null; // Valid
  }

  Future<void> _removeRepo(int index) async {
    final url = _repos[index];
    setState(() => _repos.removeAt(index));
    await _saveRepos();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.repositoryRemoved),
          action: SnackBarAction(
            label: context.l10n.undo,
            onPressed: () {
              setState(() {
                if (!_repos.contains(url)) {
                  final restoreIndex =
                      index <= _repos.length ? index : _repos.length;
                  _repos.insert(restoreIndex, url);
                }
              });
              _saveRepos();
            },
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.manageRepositoriesTitle),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'reset') {
                _resetToDefaults();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'reset',
                child: Row(
                  children: [
                    Icon(Icons.restore),
                    SizedBox(width: 8),
                    Text(context.l10n.resetDefaults),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // Status banner
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: _isCustom
                      ? colorScheme.tertiaryContainer
                      : colorScheme.surfaceContainerHigh,
                  child: Row(
                    children: [
                      Icon(
                        _isCustom ? Icons.edit : Icons.check_circle,
                        size: 16,
                        color: _isCustom
                            ? colorScheme.onTertiaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _isCustom
                            ? context.l10n.customRepositoriesCount(_repos.length)
                            : context.l10n.defaultRepositoriesCount(_repos.length),
                        style: TextStyle(
                          fontSize: 13,
                          color: _isCustom
                              ? colorScheme.onTertiaryContainer
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // Repo list
                Expanded(
                  child: _repos.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.playlist_remove, size: 48, color: colorScheme.outline),
                              const SizedBox(height: 8),
                              Text(
                                context.l10n.noRepositories,
                                style: TextStyle(color: colorScheme.outline),
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _resetToDefaults,
                                icon: const Icon(Icons.restore),
                                label: Text(context.l10n.resetDefaults),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          itemCount: _repos.length,
                          itemBuilder: (context, index) {
                            final url = _repos[index];
                            final isDefault = M3UService.defaultRepositories.contains(url);
                            return Dismissible(
                              key: ValueKey(url),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                color: Colors.red.shade700,
                                child: const Icon(Icons.delete, color: Colors.white),
                              ),
                              onDismissed: (_) => _removeRepo(index),
                              child: ListTile(
                                leading: Icon(
                                  isDefault ? Icons.cloud : Icons.link,
                                  color: isDefault
                                      ? colorScheme.primary
                                      : colorScheme.tertiary,
                                ),
                                title: Text(
                                  _friendlyName(url),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w500),
                                ),
                                subtitle: Text(
                                  url,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 20),
                                  onPressed: () => _removeRepo(index),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addRepo,
        tooltip: context.l10n.addRepository,
        child: const Icon(Icons.add),
      ),
    );
  }

  /// Extract a friendly display name from a URL.
  String _friendlyName(String url) {
    try {
      final uri = Uri.parse(url);
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.isNotEmpty) {
        return segments.last;
      }
      return uri.host;
    } catch (_) {
      return url;
    }
  }
}
