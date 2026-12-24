import 'package:bge_test_support/platform_fonts.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/create/event_chat_rules.dart';
import 'package:events/src/create/event_create_controls.dart';
import 'package:events/src/create/event_rules_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

// In a file of its own: the face loaded here stays for the whole file.

/// A menu's label is one line, so one too long is cut off (#1179). The test
/// font is far wider than a phone's, hence the real one.
void main() {
  setUpAll(loadPlatformLabelFont);

  testWidgets("the chat menus' labels are whole at 320dp wide at 2.0 text", (
    tester,
  ) async {
    useViewSize(tester, const Size(320, 568));
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates: EventsLocalizations.localizationsDelegates,
        supportedLocales: EventsLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(BgeTextScale.maxScaleFactor),
          ),
          child: child!,
        ),
        home: BgePage(
          child: ReactiveForm(
            formGroup: buildEventCreateForm(),
            child: const EventRulesSection(),
          ),
        ),
      ),
    );
    final title = find.text('Advanced: rules');
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();

    for (final (key, label) in [
      (EventChatRules.readKey, 'Who can read'),
      (EventChatRules.postKey, 'Who can post'),
    ]) {
      final finder = find.descendant(
        of: find.byKey(key),
        matching: find.text(label),
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();

      expect(
        tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
        isFalse,
        reason: label,
      );
    }
  });
}
