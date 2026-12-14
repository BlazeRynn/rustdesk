import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/desktop_choice_row.dart';
import 'package:flutter_hbb/models/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('quality presets keep the saved bitrate and respect peer support', () {
    expect(StreamQuality.fromSaved('custom', 500), StreamQuality.maximum);
    expect(StreamQuality.fromSaved('custom', 200), StreamQuality.ultra);
    expect(StreamQuality.fromSaved('best', 500), StreamQuality.hd);
    expect(StreamQuality.balanced.choices(extended: false),
        [StreamQuality.smooth, StreamQuality.balanced, StreamQuality.hd]);
    final saved = StreamQuality.fromSaved('custom', 375);
    expect(saved.choices().last.displayName((key) => key), 'Custom 375%');
  });

  testWidgets('a saved FPS stays selected until another rate is picked',
      (tester) async {
    var fps = StreamFrameRate.fromSaved('48');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 300,
          child: StatefulBuilder(
            builder: (context, update) => DesktopChoiceRow<int>(
              title: 'FPS',
              choices: StreamFrameRate.choices(fps),
              selected: fps,
              label: (value) => value.toString(),
              onChanged: (value) => update(() => fps = value),
            ),
          ),
        ),
      ),
    ));
    Finder selected(String label) => find.widgetWithText(ChoiceChip, label);
    expect(tester.widget<ChoiceChip>(selected('48')).selected, isTrue);
    await tester.tap(find.text('60'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(selected('60')).selected, isTrue);
    expect(find.text('48'), findsNothing);
    expect(find.text('120'), findsOneWidget);
  });
}
