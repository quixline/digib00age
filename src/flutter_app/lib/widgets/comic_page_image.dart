// Sizing and display of a streamed comic page (BUG-059).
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

/// A page that shows [placeholder] until its first frame, then the image, with
/// no fade. When [image] changes (screen size to full size and back) the old
/// copy stays up until the new one is ready.
class ComicPageImage extends StatefulWidget {
  final ImageProvider image;
  final BoxFit fit;
  final double? width;
  final Widget placeholder;
  final Widget error;

  const ComicPageImage({
    super.key,
    required this.image,
    required this.fit,
    required this.placeholder,
    required this.error,
    this.width,
  });

  @override
  State<ComicPageImage> createState() => _ComicPageImageState();
}

class _ComicPageImageState extends State<ComicPageImage> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    return Image(
      image: widget.image,
      fit: widget.fit,
      width: widget.width,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, _) {
        if (frame != null) _shown = true;
        return _shown ? child : widget.placeholder;
      },
      errorBuilder: (_, _, _) => widget.error,
    );
  }
}
