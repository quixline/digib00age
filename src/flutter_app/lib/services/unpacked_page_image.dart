// A page of a comic on this device as an image that waits for its bytes: a
// CBR's page while it is unpacked (v2.9 Item 4), a big CBZ page while it is
// read on another thread (v2.17 Item 1).
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'local_cbz_service.dart';
import 'pixel_budget.dart';

class UnpackedPageImage extends ImageProvider<UnpackedPageImage> {
  const UnpackedPageImage(this.service, this.filePath, this.index);

  final LocalCbzService service;
  final String filePath;
  final int index;

  @override
  Future<UnpackedPageImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<UnpackedPageImage>(this);

  @override
  ImageStreamCompleter loadImage(
          UnpackedPageImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _codec(decode),
        scale: 1.0,
        debugLabel: 'page $index of $filePath',
      );

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    final bytes = await service.readPageAsync(filePath, index);
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    // A picture with too many pixels is refused before it is decoded (v2.17
    // Item 2).
    return withPixelBudget(decode)(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is UnpackedPageImage &&
      identical(other.service, service) &&
      other.filePath == filePath &&
      other.index == index;

  @override
  int get hashCode => Object.hash(identityHashCode(service), filePath, index);

  @override
  String toString() => 'UnpackedPageImage(page $index of $filePath)';
}
