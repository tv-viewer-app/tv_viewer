import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../providers/channel_provider.dart';
import '../services/parental_controls_service.dart';
import '../widgets/pin_dialog.dart';

/// Parental Controls settings screen.
///
/// Allows the user to:
/// - Enable/disable parental controls
/// - Set or change the 4-digit PIN
/// - Select blocked content categories
/// - Confirm age (over/under 18) for adult content access
class ParentalSettingsScreen extends StatefulWidget {
  const ParentalSettingsScreen({super.key});

  @override
  State<ParentalSettingsScreen> createState() => _ParentalSettingsScreenState();
}

class _ParentalSettingsScreenState extends State<ParentalSettingsScreen> {
  final ParentalControlsService _service = ParentalControlsService.instance;

  // Common TV content categories that can be blocked
  static const List<String> _availableCategories = [
    'Adult',
    'Entertainment',
    'Movies',
    'Music',
    'News',
    'Religious',
    'Sports',
    'Kids',
    'Documentary',
    'Lifestyle',
    'Comedy',
    'Drama',
    'Horror',
    'Animation',
    'Reality',
    'Science',
    'Gaming',
  ];

  late Set<String> _selectedCategories;

  @override
  void initState() {
    super.initState();
    _selectedCategories = _service.blockedCategories.toSet();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.parentalControls),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Status card
              _buildStatusCard(theme),
              const SizedBox(height: 16),

              // Enable/Disable toggle
              _buildEnableToggle(theme),
              const SizedBox(height: 16),

              // PIN management
              _buildPinSection(theme),
              const SizedBox(height: 16),

              // Category blocking (only when enabled)
              if (_service.enabled) ...[
                _buildCategorySection(theme),
                const SizedBox(height: 16),

                // Over-18 toggle
                _buildOver18Section(theme),
                const SizedBox(height: 24),

                // Reset button
                _buildResetButton(theme),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildStatusCard(ThemeData theme) {
    final isActive = _service.enabled && _service.hasPin;
    return Card(
      color: isActive
          ? theme.colorScheme.primaryContainer
          : theme.colorScheme.surfaceVariant,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              isActive ? Icons.lock : Icons.lock_open,
              size: 32,
              color: isActive
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isActive ? context.l10n.parentalActive : context.l10n.parentalOff,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isActive
                        ? context.l10n.parentalStatus(_service.blockedCategories.length, (_service.isOver18 ? context.l10n.yes : context.l10n.no).toString())
                        : context.l10n.setupPinRestrict,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEnableToggle(ThemeData theme) {
    return Card(
      child: SwitchListTile(
        title: Text(context.l10n.enableParentalControls),
        subtitle: Text(
          _service.hasPin
              ? context.l10n.requirePinBlocked
              : context.l10n.setupPinFirst,
          style: theme.textTheme.bodySmall,
        ),
        value: _service.enabled,
        onChanged: _service.hasPin
            ? (value) async {
                if (!value) {
                  // Require PIN to disable
                  final verified = await PinDialog.show(
                    context,
                    title: context.l10n.verifyPin,
                    subtitle: context.l10n.disableParentalPin,
                    onSubmit: (pin) async => _service.verifyPin(pin),
                  );
                  if (verified) {
                    await _service.setEnabled(false);
                  }
                } else {
                  await _service.setEnabled(true);
                }
              }
            : null,
        secondary: Icon(
          _service.enabled ? Icons.shield : Icons.shield_outlined,
          color: _service.enabled ? theme.colorScheme.primary : null,
        ),
      ),
    );
  }

  Widget _buildPinSection(ThemeData theme) {
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.pin),
            title: Text(_service.hasPin ? context.l10n.changePin : context.l10n.setupPin),
            subtitle: Text(
              _service.hasPin
                  ? context.l10n.changePinDescription
                  : context.l10n.createPinProtect,
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _service.hasPin ? _showChangePinFlow() : _showSetupPinFlow(),
          ),
        ],
      ),
    );
  }

  Widget _buildCategorySection(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.category, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  context.l10n.blockedCategories,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.blockedCategoriesDescription,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: _availableCategories.map((category) {
                final isSelected = _selectedCategories.contains(category);
                return FilterChip(
                  label: Text(categoryLabel(context.l10n, category)),
                  selected: isSelected,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _selectedCategories.add(category);
                      } else {
                        _selectedCategories.remove(category);
                      }
                    });
                    _service.setBlockedCategories(
                      _selectedCategories.toList(),
                    );
                  },
                  selectedColor: theme.colorScheme.primaryContainer,
                  checkmarkColor: theme.colorScheme.primary,
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOver18Section(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.eighteen_up_rating, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  context.l10n.ageVerification,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.confirmAgeSettings,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.confirmAdult),
              subtitle: _service.isOver18
                  ? Text(
                      context.l10n.adultSettingsEnabled,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    )
                  : null,
              value: _service.isOver18,
              onChanged: (value) async {
                await _service.setOver18(value);
                if (mounted) {
                  context.read<ChannelProvider>().refreshAfterParentalChange();
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResetButton(ThemeData theme) {
    return OutlinedButton.icon(
      onPressed: _showResetConfirmation,
      icon: const Icon(Icons.restore),
      label: Text(context.l10n.resetParentalControls),
      style: OutlinedButton.styleFrom(
        foregroundColor: theme.colorScheme.error,
        side: BorderSide(color: theme.colorScheme.error),
        minimumSize: const Size(double.infinity, 48),
      ),
    );
  }

  // ------------------------------------------------------------------
  // PIN flows
  // ------------------------------------------------------------------

  Future<void> _showSetupPinFlow() async {
    String? firstPin;

    // Step 1: Enter new PIN
    final entered = await PinDialog.show(
      context,
      title: context.l10n.createPin,
      subtitle: context.l10n.createPinHint,
      onSubmit: (pin) async {
        if (!ParentalControlsService.validatePinFormat(pin)) {
          return false;
        }
        firstPin = pin;
        return true;
      },
    );
    if (!entered || firstPin == null || !mounted) return;

    // Step 2: Confirm PIN
    final confirmed = await PinDialog.show(
      context,
      title: context.l10n.confirmPin,
      subtitle: context.l10n.confirmPinHint,
      onSubmit: (pin) async {
        return pin == firstPin;
      },
    );
    if (!confirmed || !mounted) return;

    // Set up the PIN
    await _service.setupPin(firstPin!);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.pinSetupSuccess),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showChangePinFlow() async {
    // Step 1: Verify current PIN
    final verified = await PinDialog.show(
      context,
      title: context.l10n.currentPin,
      subtitle: context.l10n.currentPinHint,
      onSubmit: (pin) async => _service.verifyPin(pin),
    );
    if (!verified || !mounted) return;

    // Step 2: Enter new PIN
    String? newPin;
    final entered = await PinDialog.show(
      context,
      title: context.l10n.newPin,
      subtitle: context.l10n.newPinHint,
      onSubmit: (pin) async {
        if (!ParentalControlsService.validatePinFormat(pin)) {
          return false;
        }
        newPin = pin;
        return true;
      },
    );
    if (!entered || newPin == null || !mounted) return;

    // Step 3: Confirm new PIN
    final confirmed = await PinDialog.show(
      context,
      title: context.l10n.confirmNewPin,
      subtitle: context.l10n.confirmNewPinHint,
      onSubmit: (pin) async {
        return pin == newPin;
      },
    );
    if (!confirmed || !mounted) return;

    // Change the PIN (we already verified old PIN, just set new one directly)
    await _service.setupPin(newPin!);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.pinChanged),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showResetConfirmation() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.resetParentalTitle),
        content: Text(
          context.l10n.resetParentalConfirm,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(context.l10n.reset),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    // Require PIN verification to reset
    final verified = await PinDialog.show(
      context,
      title: context.l10n.verifyPin,
      subtitle: context.l10n.resetPinHint,
      onSubmit: (pin) async => _service.verifyPin(pin),
    );

    if (!verified || !mounted) return;

    // We already verified the PIN above, so directly clear settings
    await _service.setBlockedCategories([]);
    await _service.setOver18(false);
    await _service.setEnabled(false);

    setState(() {
      _selectedCategories = {};
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.parentalReset),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}
