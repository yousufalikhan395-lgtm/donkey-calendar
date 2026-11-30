import 'package:flutter/material.dart';

import '../services/calendar_tool_executor.dart';
import '../theme.dart';

/// Small confirmation row for an AI edit/delete/complete/reminder action,
/// with an inline Undo action.
class ChangeCard extends StatelessWidget {
  final EventChange change;
  final VoidCallback onUndo;

  const ChangeCard({super.key, required this.change, required this.onUndo});

  IconData get _icon => switch (change.type) {
        'deleted' => Icons.delete_outline_rounded,
        'restored' => Icons.restore_rounded,
        'completed' => Icons.check_circle_outline_rounded,
        'snoozed' => Icons.notifications_active_outlined,
        _ => Icons.edit_outlined,
      };

  Color get _tint => switch (change.type) {
        'deleted' => const Color(0xFFBC4A2C),
        'completed' => AppColors.accent,
        'snoozed' => const Color(0xFF3B5BBF),
        _ => AppColors.accentInk,
      };

  @override
  Widget build(BuildContext context) {
    final label = change.label ??
        '${change.type[0].toUpperCase()}${change.type.substring(1)} “${change.before?.title ?? 'event'}”';
    return Container(
      margin: const EdgeInsets.only(bottom: 8, right: 24),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
        boxShadow: AppColors.cardShadow,
      ),
      child: Row(children: [
        Icon(_icon, size: 18, color: _tint),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                height: 1.3,
                color: AppColors.text),
          ),
        ),
        TextButton(
          onPressed: onUndo,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('Undo', style: TextStyle(fontSize: 12.5)),
        ),
      ]),
    );
  }
}
