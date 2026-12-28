// A shared icon (src/design/icons.json), drawn like Icon: the surrounding IconTheme's
// size and colour unless given.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/tokens.dart';

class DigIcon extends StatelessWidget {
  /// One of the DigIcons drawings.
  final String svg;
  final double? size;
  final Color? color;

  const DigIcon(this.svg, {super.key, this.size, this.color});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    return SvgPicture.string(
      svg,
      width: side,
      height: side,
      theme: SvgTheme(currentColor: color ?? theme.color ?? AppColors.of(context).textPrimary),
    );
  }
}
