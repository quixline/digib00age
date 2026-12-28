// Sizing of a streamed comic page's picture (BUG-059). The page itself is
// drawn by FittedPage.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// The width a streamed page is decoded to: the longer side of this device's
/// screen in physical pixels. That covers a fit-to-screen page in either
/// orientation, and doesn't change on rotation.
int pageDecodeWidth(BuildContext context) =>
    View.of(context).display.size.longestSide.ceil();

/// Makes sure the image cache can hold the previous, current and next page at
/// [decodeWidth], taking a comic page as about 1.6 times as tall as it is wide.
/// Only ever raises the limit.
void reservePageCache(int decodeWidth) {
  final needed = 3 * decodeWidth * (decodeWidth * 8 ~/ 5) * 4; // 4 bytes a pixel
  final cache = PaintingBinding.instance.imageCache;
  if (cache.maximumSizeBytes < needed) cache.maximumSizeBytes = needed;
}
