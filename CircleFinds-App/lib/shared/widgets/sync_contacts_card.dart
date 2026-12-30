import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/public_user.dart';
import '../../core/services/contact_sync_service.dart';
import '../../core/state/session_controller.dart';

/// Instagram-style "sync your contacts" prompt — used on Home (as a leading
/// carousel-width item) and the Search page's People tab (full width above
/// the empty state). Hides itself once contacts access is already granted;
/// [onSynced] lets the host page refresh its own suggestions after a
/// successful sync (this card doesn't render the matches itself).
class SyncContactsCard extends StatefulWidget {
  const SyncContactsCard({
    super.key,
    required this.onSynced,
    this.compact = false,
    this.onVisibilityChanged,
    this.message = 'Find which of your friends use this app',
    this.buttonLabel = 'Find',
  });

  final ValueChanged<List<PublicUser>> onSynced;

  /// true = a narrow vertical card sized to slot into the Home feed's
  /// people-you-may-know carousel (matches its 132x196 card size). false
  /// (default) = a full-width horizontal bar, e.g. above Search's People
  /// results.
  final bool compact;

  /// Fires once (with false) if the card decides to hide itself — either on
  /// mount (access already granted) or right after a successful sync — so a
  /// host that lays out around this card (e.g. skipping it entirely when
  /// there's nothing else to show) can react.
  final ValueChanged<bool>? onVisibilityChanged;

  /// The prompt beside the Find button, for hosts that want to say why
  /// syncing helps right there.
  final String message;

  /// The button's text.
  final String buttonLabel;

  @override
  State<SyncContactsCard> createState() => _SyncContactsCardState();
}

class _SyncContactsCardState extends State<SyncContactsCard> {
  static const _service = ContactSyncService();
  bool _hidden = false;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _service.status().then((status) {
      if (!mounted || !status.isGranted) return;
      setState(() => _hidden = true);
      widget.onVisibilityChanged?.call(false);
    });
  }

  Future<void> _sync() async {
    final session = context.read<SessionController>();
    setState(() => _syncing = true);
    final matches = await _service.requestAndSync(context, session);
    if (!mounted) return;
    setState(() => _syncing = false);
    if (matches != null) {
      setState(() => _hidden = true);
      widget.onVisibilityChanged?.call(false);
      widget.onSynced(matches);
    }
  }

  Widget _buildButton() {
    return _syncing
        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
        : Text(widget.buttonLabel);
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();

    if (widget.compact) {
      // Margin + bottom-pinned button mirror the carousel's suggestion cards
      // (default Card margin, Spacer before the button) so the action buttons
      // line up across the row.
      return Container(
        width: 132,
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.secondaryBackground),
        ),
        child: Column(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.contacts_outlined, color: AppTheme.primary, size: 30),
                  const SizedBox(height: 10),
                  Text(
                    widget.message,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppTheme.primaryText,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: double.infinity,
              height: 32,
              child: OutlinedButton(
                onPressed: _syncing ? null : _sync,
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                child: _buildButton(),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.secondaryBackground),
      ),
      child: Row(
        children: [
          const Icon(Icons.contacts_outlined, color: AppTheme.primary, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              widget.message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            onPressed: _syncing ? null : _sync,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            child: _buildButton(),
          ),
        ],
      ),
    );
  }
}
