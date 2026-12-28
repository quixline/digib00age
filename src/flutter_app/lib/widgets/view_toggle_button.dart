// The square grid and list buttons above a page of cards.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/tokens.dart';

class ViewToggleButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final String? tooltip;

  const ViewToggleButton({
    super.key,
    required this.icon,
    required this.active,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final button = Material(
      color: active ? colors.surfaceRaised : Colors.transparent,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          ),
          child: Icon(icon,
              size: 18,
              color: active ? colors.textPrimary : colors.textMuted),
        ),
      ),
    );
    final words = tooltip;
    return words == null ? button : Tooltip(message: words, child: button);
  }
}
