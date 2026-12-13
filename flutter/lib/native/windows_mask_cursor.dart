import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Flutter's Windows cursor channel takes BGRA but no independent AND mask.
class WindowsMaskCursor extends MouseCursor {
  final Uint8List pixels;
  final int width;
  final int height;
  final int hotX;
  final int hotY;
  final double scale;

  const WindowsMaskCursor(
      this.pixels, this.width, this.height, this.hotX, this.hotY, this.scale);

  @override
  String get debugDescription => 'WindowsMaskCursor';

  @override
  MouseCursorSession createSession(int device) => _MaskSession(this, device);

  @override
  bool operator ==(Object other) =>
      other is WindowsMaskCursor &&
      identical(pixels, other.pixels) &&
      width == other.width &&
      height == other.height &&
      hotX == other.hotX &&
      hotY == other.hotY &&
      scale == other.scale;

  @override
  int get hashCode => Object.hash(pixels, width, height, hotX, hotY, scale);
}

class _MaskSession extends MouseCursorSession {
  static const _channel = MethodChannel('org.rustdesk.rustdesk/mask_cursor');

  _MaskSession(WindowsMaskCursor super.cursor, super.device);

  @override
  Future<void> activate() async {
    final c = cursor as WindowsMaskCursor;
    try {
      await _channel.invokeMethod<void>('set', [
        Int32List.fromList([c.width, c.height, c.hotX, c.hotY]),
        c.scale,
        c.pixels,
      ]);
    } on PlatformException catch (e) {
      debugPrint('Windows masked cursor: $e');
    }
  }

  @override
  void dispose() {
    unawaited(_channel.invokeMethod<void>('clear').catchError((Object e) {
      debugPrint('Clearing Windows masked cursor: $e');
    }));
  }
}
