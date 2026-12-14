import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/windows_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('More settings are opt-in and can be collapsed again',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SettingsDisclosure(
                label: 'More', builder: (_) => const Text('Hardware codec')))));
    expect(find.text('Hardware codec'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Hardware codec'), findsOneWidget);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Hardware codec'), findsNothing);
  });

  testWidgets('Locked switches keep a white thumb and lose the active blue',
      (tester) async {
    for (final theme in [ThemeData.light(), ThemeData.dark()]) {
      await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
              body: Column(children: [
            SettingSwitch(label: 'Enabled', value: true, onChanged: (_) {}),
            const SettingSwitch(label: 'Locked', value: true, onChanged: null),
          ]))));
      await tester.pumpAndSettle();
      final switches = tester.widgetList<Switch>(find.byType(Switch));
      const active = {WidgetState.selected};
      const locked = {WidgetState.selected, WidgetState.disabled};
      expect(switches.first.thumbColor?.resolve(active), Colors.white);
      expect(switches.last.thumbColor?.resolve(locked), Colors.white);
      final blue = switches.first.trackColor?.resolve(active);
      expect(blue, const Color(0xff0067c0));
      expect(switches.last.trackColor?.resolve(locked), isNot(blue));
      await tester.tap(find.text('Locked'));
      await tester.pumpAndSettle();
      expect(tester.widgetList<Switch>(find.byType(Switch)).last.value, isTrue);
    }
  });

  testWidgets('Settings menu stays compact and respects the lock',
      (tester) async {
    int? selection;
    Widget form(bool locked) => MaterialApp(
        home: Scaffold(
            body: SettingsDropdown(
                labels: const ['Custom', 'View only'],
                selected: 0,
                onChanged: locked ? null : (value) => selection = value)));

    await tester.pumpWidget(form(true));
    expect(
        tester.getSize(find.byType(PopupMenuButton<int>)), const Size(220, 26));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(find.text('View only'), findsNothing);

    await tester.pumpWidget(form(false));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View only'));
    await tester.pumpAndSettle();
    expect(selection, 1);
  });
}
