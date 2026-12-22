// A limit on how many pixels a page or cover may have (v2.17 Item 2). A PNG of
// plain colour packs very small yet can say it is 20,000 pixels square, and a
// PNG can't be decoded at a smaller size: it is decoded whole and then shrunk,
// which takes gigabytes. Its size is read from its header first, and a picture
// over the limit is refused before it is decoded.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// The most pixels a picture may have: a page several times the size of any
/// real scan.
const maxPicturePixels = 100 * 1000 * 1000;

/// A picture refused for its size, before it was decoded.
class PictureTooLarge implements Exception {
  const PictureTooLarge(this.width, this.height);
  final int width;
  final int height;

  @override
  String toString() => 'The picture is too large to show ($width × $height)';
}

/// Throws [PictureTooLarge] if a picture of [width] by [height] is over the
/// limit.
void checkPixels(int width, int height, {int budget = maxPicturePixels}) {
  if (width * height > budget) throw PictureTooLarge(width, height);
}

/// [decode], refusing a picture over the limit before it is decoded. Its size
/// is read from its header first, so that it can be given to a decoder that
/// shrinks it, such as [ResizeImage]'s.
ImageDecoderCallback withPixelBudget(ImageDecoderCallback decode,
        {int budget = maxPicturePixels}) =>
    (ui.ImmutableBuffer buffer,
        {ui.TargetImageSizeCallback? getTargetSize}) async {
      await checkBuffer(buffer, budget: budget);
      return decode(buffer, getTargetSize: getTargetSize);
    };

/// Throws [PictureTooLarge] if the picture in [buffer] is over the limit,
/// reading only its header. Disposes [buffer] if it throws, as a decoder would.
Future<void> checkBuffer(ui.ImmutableBuffer buffer,
    {int budget = maxPicturePixels}) async {
  final ui.ImageDescriptor descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
  } catch (_) {
    buffer.dispose();
    rethrow;
  }
  try {
    checkPixels(descriptor.width, descriptor.height, budget: budget);
  } catch (_) {
    buffer.dispose();
    rethrow;
  } finally {
    descriptor.dispose();
  }
}

/// [image], refusing a picture over the limit. For pages from the server; a
/// page on the device has the limit in its own provider.
class PixelBudgetImage extends ImageProvider<PixelBudgetKey> {
  const PixelBudgetImage(this.image, {this.budget = maxPicturePixels});

  final ImageProvider image;
  final int budget;

  @override
  Future<PixelBudgetKey> obtainKey(ImageConfiguration configuration) =>
      // Stays synchronous when the picture's own key is.
      image
          .obtainKey(configuration)
          .then((key) => PixelBudgetKey(key, budget));

  @override
  ImageStreamCompleter loadImage(
          PixelBudgetKey key, ImageDecoderCallback decode) =>
      // ignore: invalid_use_of_protected_member
      image.loadImage(key.inner, withPixelBudget(decode, budget: budget));

  @override
  bool operator ==(Object other) =>
      other is PixelBudgetImage &&
      other.image == image &&
      other.budget == budget;

  @override
  int get hashCode => Object.hash(image, budget);

  @override
  String toString() => 'PixelBudgetImage($image)';
}

/// The cache key of a [PixelBudgetImage]: its picture's own, kept apart from
/// the same picture shown without the limit.
@immutable
class PixelBudgetKey {
  const PixelBudgetKey(this.inner, this.budget);
  final Object inner;
  final int budget;

  @override
  bool operator ==(Object other) =>
      other is PixelBudgetKey && other.inner == inner && other.budget == budget;

  @override
  int get hashCode => Object.hash(inner, budget);
}
