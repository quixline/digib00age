// The accent pill that goes back, or marks a whole series read.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/tokens.dart';

class PillButton extends StatelessWidget {
  const PillButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final corners = BorderRadius.circular(AppSpacing.radiusPill);
    return Material(
      color: colors.accent,
      borderRadius: corners,
      child: InkWell(
        borderRadius: corners,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            label,
            style: AppText.of(context).label(size: 13, color: colors.onAccent),
          ),
        ),
      ),
    );
  }
}
