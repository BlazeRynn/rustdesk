import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_hbb/native/windows_mask_cursor.dart';
import 'package:flutter_hbb/utils/xor_cursor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows keeps the color mask until the drag ends', () async {
    const channel = MethodChannel('org.rustdesk.rustdesk/mask_cursor');
    final calls = <MethodCall>[];
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final pixels = Uint8List.fromList([18, 52, 250, 0, 250, 52, 18, 255]);
    final manager = MouseCursorManager(SystemMouseCursors.basic);
    for (var i = 0; i < 2; i++) {
      manager.handleDeviceCursorUpdate(
          1, null, [WindowsMaskCursor(pixels, 2, 1, 1, 0, 1.25)]);
    }
    manager.handleDeviceCursorUpdate(1, null, [SystemMouseCursors.basic]);
    expect(calls.map((call) => call.method), ['set', 'clear']);
    expect(calls.first.arguments, [
      [2, 1, 1, 0],
      1.25,
      pixels,
    ]);
  });

  test(
      'a moving cursor inverts the destination, preserves color and transparency',
      () async {
    final cursor = await XorCursor.decode(
        Uint8List.fromList([255, 255, 255, 0, 250, 52, 18, 255, 0, 0, 0, 0]),
        3,
        1);
    expect(cursor, isNotNull);
    addTearDown(cursor!.dispose);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff204060), ui.BlendMode.src);
    canvas.drawRect(const ui.Rect.fromLTWH(0, 1, 3, 1),
        ui.Paint()..color = const ui.Color(0xffff0000));
    final pointer = ValueNotifier<ui.Offset?>(ui.Offset.zero);
    addTearDown(pointer.dispose);
    final painter = cursor.painter(-1, -1, 1, pointer: pointer);
    painter.paint(canvas, const ui.Size(3, 2));
    pointer.value = const ui.Offset(0, 1);
    painter.paint(canvas, const ui.Size(3, 2));
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(3, 2);
    addTearDown(image.dispose);
    final data = await image.toByteData();
    expect([
      for (var i = 0; i < 24; i += 4) data!.getUint32(i)
    ], [
      0xdfbf9fff,
      0xfa3412ff,
      0x204060ff,
      0x00ffffff,
      0xfa3412ff,
      0xff0000ff
    ]);
  });

  test(
      'a scaled touch cursor keeps the hotspot and inverts only marked channels',
      () async {
    final cursor = await XorCursor.decode(
        Uint8List.fromList([0, 0, 0, 0, 255, 0, 255, 0]), 2, 1);
    addTearDown(cursor!.dispose);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff204060), ui.BlendMode.src);
    cursor.painter(-2, -1, 2).paint(canvas, const ui.Size(3, 1));
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(3, 1);
    addTearDown(image.dispose);
    final data = await image.toByteData();
    expect(data!.buffer.asUint8List(),
        [223, 64, 159, 255, 223, 64, 159, 255, 32, 64, 96, 255]);
  });
}
