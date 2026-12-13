import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

/// Two adjacent planes share one image and one lifetime. The portable shape
/// includes a one-pixel outline on each side, the two planes do not.
class XorCursor {
  final ui.Image _atlas;
  final ui.Size _size;

  XorCursor._(this._atlas)
      : _size = ui.Size(_atlas.width / 2, _atlas.height.toDouble());

  static Future<XorCursor?> decode(Uint8List pixels, int w, int h) async {
    if (w < 1 || h < 1 || w > 510 || h > 510 || pixels.length != w * h * 4) {
      return null;
    }
    final planes = Uint8List(pixels.length * 2);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final src = (y * w + x) * 4;
        final copy = pixels[src + 3] == 255;
        final dst = (y * w * 2 + x + (copy ? 0 : w)) * 4;
        // For a binary operand per channel, |dst - src| is bitwise XOR.
        // Never interpret arbitrary color bytes as a difference blend.
        for (var c = 0; c < 3; c++) {
          final v = pixels[src + c];
          if (!copy && v != 0 && v != 255) return null;
          planes[dst + c] = v;
        }
        if (!copy && pixels[src + 3] != 0) return null;
        if (copy || pixels[src] + pixels[src + 1] + pixels[src + 2] != 0) {
          planes[dst + 3] = 255;
        }
      }
    }
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(planes);
      descriptor = ui.ImageDescriptor.raw(buffer,
          width: w * 2, height: h, pixelFormat: ui.PixelFormat.rgba8888);
      codec = await descriptor.instantiateCodec();
      return XorCursor._((await codec.getNextFrame()).image);
    } catch (e) {
      debugPrint('Could not decode masked cursor: $e');
      return null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  void dispose() => _atlas.dispose();

  CustomPainter painter(double x, double y, double scale,
          {ValueListenable<Offset?>? pointer}) =>
      _XorPainter(this, Offset(x + 1, y + 1), scale, pointer);

  void _draw(Canvas canvas, Offset origin, double scale) {
    final target = origin & (_size * scale);
    final copy = Offset.zero & _size;
    final invert = copy.shift(Offset(_size.width, 0));
    final paint = Paint()..filterQuality = FilterQuality.none;
    canvas.drawImageRect(_atlas, copy, target, paint);
    canvas.drawImageRect(
        _atlas, invert, target, paint..blendMode = BlendMode.difference);
  }
}

class _XorPainter extends CustomPainter {
  final XorCursor cursor;
  final Offset offset;
  final double scale;
  final ValueListenable<Offset?>? pointer;

  _XorPainter(this.cursor, this.offset, this.scale, this.pointer)
      : super(repaint: pointer);

  @override
  void paint(Canvas canvas, Size size) {
    final position = pointer == null ? Offset.zero : pointer!.value;
    if (position == null || !offset.isFinite || !scale.isFinite || scale <= 0) {
      return;
    }
    canvas.save();
    if (pointer != null) canvas.clipRect(Offset.zero & size);
    cursor._draw(canvas, position + offset * scale, scale);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_XorPainter old) =>
      cursor != old.cursor ||
      offset != old.offset ||
      scale != old.scale ||
      pointer != old.pointer;
}
