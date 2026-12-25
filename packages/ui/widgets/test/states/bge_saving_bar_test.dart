import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

void main() {
  Widget app({required bool saving}) => MaterialApp(
    theme: BgeTheme.light(),
    home: Scaffold(
      body: Column(
        children: [
          BgeSavingBar(saving: saving, label: 'Saving…'),
          const Text('below'),
        ],
      ),
    ),
  );

  testWidgets('keeps its height whether it shows the bar or not', (
    tester,
  ) async {
    await tester.pumpWidget(app(saving: false));
    final resting = tester.getTopLeft(find.text('below')).dy;
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.pumpWidget(app(saving: true));

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.getTopLeft(find.text('below')).dy, resting);
  });

  testWidgets('says its label in a live region, and only while saving', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(app(saving: false));
    expect(find.bySemanticsLabel('Saving…'), findsNothing);

    await tester.pumpWidget(app(saving: true));

    expect(
      tester.getSemantics(find.bySemanticsLabel('Saving…')),
      isSemantics(isLiveRegion: true, label: 'Saving…'),
    );
    handle.dispose();
  });
}
