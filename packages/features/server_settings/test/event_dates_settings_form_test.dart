import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:server_settings/src/widgets/event_dates_settings_form.dart';
import 'package:server_settings/src/widgets/settings_group_binding.dart';

import 'support/fake_system_settings_remote.dart';
import 'support/harness.dart';

const _autoEndInvalidCopy = 'Enter a whole number from 1 to 72.';
const _selfCheckInInvalidCopy = 'Enter a whole number from 0 to 12.';
const _autoEndHelperCopy =
    "A date that's been opened or checked into ends on its own at its "
    'scheduled end or this many hours after it went live, whichever is later. '
    "After it's reopened, it ends this many hours later. A change applies at "
    'once, including to dates that are live now. From 1 to 72 hours.';
const _selfCheckInHelperCopy =
    "How early attendees can check themselves in to a date that isn't live "
    'yet. 0 means from the start. From 0 to 12 hours.';

void main() {
  late List<SystemSettingsPatch> saves;

  setUp(() => saves = []);

  Future<void> pumpForm(WidgetTester tester, {bool maySave = true}) async {
    await pumpOnPage(
      tester,
      EventDatesSettingsForm(
        binding: SettingsGroupBinding(
          settings: settingsFixture(),
          revision: 1,
          maySave: maySave,
          saving: false,
          otherGroupSaving: false,
          onSave: saves.add,
          onEdited: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder autoEnd() => find.byKey(EventDatesSettingsForm.autoEndFieldKey);

  Finder selfCheckIn() =>
      find.byKey(EventDatesSettingsForm.selfCheckInFieldKey);

  EditableText editable(WidgetTester tester, Finder field) =>
      tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );

  Future<void> enter(WidgetTester tester, Finder field, String text) async {
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    final button = find.byKey(EventDatesSettingsForm.saveKey);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('shows both settings, each explained', (tester) async {
    await pumpForm(tester);

    expect(find.text('Hours a live date lasts'), findsOneWidget);
    expect(
      find.text('Hours before the start that check-in opens'),
      findsOneWidget,
    );
    expect(editable(tester, autoEnd()).controller.text, '12');
    expect(editable(tester, selfCheckIn()).controller.text, '2');
    expect(find.text(_autoEndHelperCopy), findsOneWidget);
    expect(find.text(_selfCheckInHelperCopy), findsOneWidget);
  });

  testWidgets('a changed live date length is saved alone', (tester) async {
    await pumpForm(tester);
    await enter(tester, autoEnd(), '24');

    await save(tester);

    expect(saves, [const SystemSettingsPatch(liveDateAutoEndHours: 24)]);
  });

  testWidgets('Enter in the check-in field saves', (tester) async {
    await pumpForm(tester);
    await enter(tester, selfCheckIn(), '4');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(saves, [const SystemSettingsPatch(selfCheckInHoursBeforeStart: 4)]);
  });

  testWidgets('0 hours is taken for self check-in and refused for the live '
      'date', (tester) async {
    await pumpForm(tester);
    await enter(tester, selfCheckIn(), '0');

    await save(tester);

    expect(saves, [const SystemSettingsPatch(selfCheckInHoursBeforeStart: 0)]);
    saves.clear();

    await enter(tester, autoEnd(), '0');
    await save(tester);

    expect(find.text(_autoEndInvalidCopy), findsOneWidget);
    expect(saves, isEmpty);
  });

  testWidgets('each field says its range when what is typed is outside it', (
    tester,
  ) async {
    await pumpForm(tester);
    await enter(tester, autoEnd(), '73');
    await enter(tester, selfCheckIn(), '13');

    await save(tester);

    expect(find.text(_autoEndInvalidCopy), findsOneWidget);
    expect(find.text(_selfCheckInInvalidCopy), findsOneWidget);
    expect(saves, isEmpty);
  });

  testWidgets('explains both settings in full at 320dp and 200% text', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpForm(tester);

    for (final copy in [_autoEndHelperCopy, _selfCheckInHelperCopy]) {
      expect(
        tester.renderObject<RenderParagraph>(find.text(copy)).didExceedMaxLines,
        isFalse,
        reason: copy,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a role that may not save sees both fields read-only', (
    tester,
  ) async {
    await pumpForm(tester, maySave: false);

    expect(editable(tester, autoEnd()).readOnly, isTrue);
    expect(editable(tester, selfCheckIn()).readOnly, isTrue);
    expect(find.byKey(EventDatesSettingsForm.saveKey), findsNothing);
  });
}
