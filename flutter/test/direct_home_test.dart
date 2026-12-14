import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/direct_home.dart';
import 'package:flutter_hbb/desktop/widgets/windows_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('local details stay hidden until opened and can be collapsed',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: LocalAccessBar(
          status: const Text('Stopped'),
          label: 'Your Desktop',
          details: (_) => const Text('192.0.2.1'),
        ),
      ),
    ));
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.text('192.0.2.1'), findsNothing);
    await tester.tap(find.text('Your Desktop'));
    await tester.pump();
    expect(find.text('192.0.2.1'), findsOneWidget);
    await tester.tap(find.text('Your Desktop'));
    await tester.pump();
    expect(find.text('192.0.2.1'), findsNothing);
  });

  testWidgets('five thumbnails fit across a 677-pixel home window',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 653,
          child: DeviceGrid(
            count: 6,
            itemBuilder: (_, index) => Text('Device $index'),
          ),
        ),
      ),
    ));

    double top(int index) => tester.getTopLeft(find.text('Device $index')).dy;
    expect(top(4), top(0));
    expect(top(5), greaterThan(top(0)));
  });

  testWidgets('a locked switch cannot be changed by clicking its label',
      (tester) async {
    var changes = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const SettingSwitch(label: 'Locked', value: true, onChanged: null),
          SettingSwitch(
              label: 'Editable', value: false, onChanged: (_) => changes++),
        ]),
      ),
    ));
    await tester.tap(find.text('Locked'));
    expect(changes, 0);
    await tester.tap(find.text('Editable'));
    expect(changes, 1);
  });
}
