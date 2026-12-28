// Where a comic exists, as a small icon: on covers, list rows and filter pills
// (v2.8 Item 2).
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../theme/tokens.dart';

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});

  final LocalStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // The icons sit on their own fill, so they read the same over any cover and
    // in either theme.
    final (icon, fill, edge) = switch (status) {
      LocalStatus.serverAndDevice => (
          Icons.dns_outlined,
          colors.accent,
          colors.accent
        ),
      LocalStatus.deviceOnly => (
          Icons.tablet_android,
          Colors.black,
          colors.textMuted
        ),
      LocalStatus.notChecked => (Icons.question_mark, Colors.black, null),
    };
    final box = Container(
      width: 26,
      height: 24,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(5),
        border: edge == null ? null : Border.all(color: edge),
      ),
      child: Icon(icon, size: 15, color: Colors.white),
    );
    return Semantics(
      label: status.label,
      child: edge == null
          ? CustomPaint(foregroundPainter: const _DashedEdge(), child: box)
          : box,
    );
  }
}

// A broken edge, for a status that isn't known yet.
class _DashedEdge extends CustomPainter {
  const _DashedEdge();

  static const _dash = 4.0;
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5), const Radius.circular(5)));
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke;
    for (final ui.PathMetric side in outline.computeMetrics()) {
      for (var at = 0.0; at < side.length; at += _dash + _gap) {
        canvas.drawPath(side.extractPath(at, at + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedEdge old) => false;
}
