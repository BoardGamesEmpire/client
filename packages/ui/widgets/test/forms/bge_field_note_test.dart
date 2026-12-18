import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _noteKey = Key('note');

Widget _host(FormGroup form) => MaterialApp(
  home: Scaffold(
    body: ReactiveForm(
      formGroup: form,
      child: Column(
        children: [
          BgeFieldNote<int>(
            formControlName: 'n',
            textKey: _noteKey,
            noteFor: (n) => n == null || n.isEven ? null : '$n is odd',
          ),
        ],
      ),
    ),
  ),
);

FormGroup _form(int? value) {
  final form = FormGroup({'n': FormControl<int>(value: value)});
  addTearDown(form.dispose);
  return form;
}

void main() {
  group('BgeFieldNote', () {
    testWidgets('shows the line for the value, in a live region', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_form(3)));

      expect(tester.widget<Text>(find.byKey(_noteKey)).data, '3 is odd');
      expect(
        tester.getSemantics(find.byKey(_noteKey)),
        isSemantics(label: '3 is odd', isLiveRegion: true),
      );
      handle.dispose();
    });

    testWidgets('draws nothing, gap included, without a line', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_form(2)));

      expect(find.byKey(_noteKey), findsNothing);
      expect(
        tester.getSize(find.byType(BgeFieldNote<int>)).height,
        0,
      );
    });

    testWidgets('follows the control', (tester) async {
      final form = _form(2);
      await tester.pumpWidget(_host(form));

      form.control('n').value = 5;
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(_noteKey)).data, '5 is odd');

      form.control('n').value = null;
      await tester.pumpAndSettle();
      expect(find.byKey(_noteKey), findsNothing);
    });
  });

  group('BgeNoteText', () {
    Widget host(Widget note) => MaterialApp(
      theme: BgeTheme.light(),
      home: Scaffold(body: Column(children: [note])),
    );

    for (final live in [true, false]) {
      testWidgets('a note is one node, and a live region only when asked '
          '(live: $live)', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          host(BgeNoteText('Say it once', live: live, textKey: _noteKey)),
        );

        expect(find.semantics.byLabel('Say it once'), findsOneWidget);
        expect(
          tester.getSemantics(find.byKey(_noteKey)),
          isSemantics(label: 'Say it once', isLiveRegion: live),
        );
        handle.dispose();
      });
    }

    testWidgets('is a live region unless told otherwise', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const BgeNoteText('Heard as it comes')));

      expect(
        tester.getSemantics(find.text('Heard as it comes')),
        isSemantics(label: 'Heard as it comes', isLiveRegion: true),
      );
      handle.dispose();
    });

    testWidgets('is quiet text in the small body style', (tester) async {
      await tester.pumpWidget(
        host(const BgeNoteText('Quiet', textKey: _noteKey)),
      );

      final theme = Theme.of(tester.element(find.byKey(_noteKey)));
      final style = tester.widget<Text>(find.byKey(_noteKey)).style;
      expect(
        style,
        theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
      expect(style?.color, theme.colorScheme.onSurfaceVariant);
    });
  });
}
