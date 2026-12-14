import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/auto_hide_toolbar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget session({bool pinned = false}) {
    bool collapsed = false;
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: StatefulBuilder(
            builder: (context, update) => AutoHideToolbar(
              horizontal: true,
              pinned: pinned,
              dragging: false,
              collapsed: collapsed,
              onCollapse: (value) => update(() => collapsed = value),
              builder: (context) => MenuBar(children: [
                SubmenuButton(
                  onOpen: AutoHideToolbar.of(context)!.menuOpened,
                  onClose: AutoHideToolbar.of(context)!.menuClosed,
                  menuChildren: [
                    MenuItemButton(onPressed: () {}, child: const Text('FPS')),
                  ],
                  child: const Text('Display'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
      'Idle toolbar disappears, reveals on edge hover and protects menus',
      (tester) async {
    await tester.pumpWidget(session());
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Display'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(400, 2));
    await tester.pumpAndSettle();
    expect(find.text('Display'), findsOneWidget);
    await mouse.moveTo(tester.getCenter(find.text('Display')));
    await mouse.down(tester.getCenter(find.text('Display')));
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(find.text('FPS')));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('FPS'), findsOneWidget);
    await tester.tap(find.text('FPS'));
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(400, 300));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Display'), findsNothing);
  });

  testWidgets('A pinned toolbar stays available', (tester) async {
    await tester.pumpWidget(session(pinned: true));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Display'), findsOneWidget);
  });
}
