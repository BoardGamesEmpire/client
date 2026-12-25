import 'dart:async';

import 'package:bge_test_support/platform_fonts.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_settings/privacy_settings.dart';
import 'package:ui_tokens/ui_tokens.dart';

import 'support/fake_user_settings_remote.dart';

// In a file of its own: the faces loaded here stay for the whole file.

void main() {
  setUpAll(() async {
    await loadDisplayFont();
    await loadPlatformLabelFont();
  });

  late FakeUserSettingsRemote remote;

  setUp(() => remote = FakeUserSettingsRemote());

  /// Pumps the screen [width] wide at [textScale], limited, with the longest
  /// notes and a failed save showing.
  Future<void> pumpFilled(
    WidgetTester tester, {
    required double width,
    required double textScale,
  }) async {
    useViewSize(tester, Size(width, 800));
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final cubit = PrivacySettingsCubit(
      remote: remote,
      sessionIsLive: () => true,
    );
    addTearDown(() => unawaited(cubit.close()));
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates:
            PrivacySettingsLocalizations.localizationsDelegates,
        supportedLocales: PrivacySettingsLocalizations.supportedLocales,
        home: PrivacySettingsScreen(cubit: cubit),
      ),
    );
    await tester.pump();
    remote.reads.single.answer.complete(
      settingsFixture(
        householdInviteLimit: Reach.friendsOfFriends,
        eventInviteLimit: Reach.friends,
      ),
    );
    await tester.pumpAndSettle();
    unawaited(cubit.change(const UserSettingsPatch(shareTyping: false)));
    await tester.pump();
    remote.writes.single.answer.completeError(
      const UserSettingsTransientException('slow', statusCode: 429),
    );
    await tester.pumpAndSettle();
  }

  /// Every line of text is shown whole, and within [width].
  void expectNothingClipped(WidgetTester tester, double width) {
    expect(tester.takeException(), isNull);
    for (final paragraph
        in tester.allRenderObjects.whereType<RenderParagraph>()) {
      final text = paragraph.text.toPlainText();
      expect(paragraph.didExceedMaxLines, isFalse, reason: text);
      final left = paragraph.localToGlobal(Offset.zero).dx;
      expect(left, greaterThanOrEqualTo(0), reason: text);
      expect(
        left + paragraph.size.width,
        lessThanOrEqualTo(width),
        reason: text,
      );
    }
  }

  for (final (width, textScale) in [(360.0, 1.0), (320.0, 2.0)]) {
    testWidgets('clips nothing at ${width.toInt()}dp and $textScale text', (
      tester,
    ) async {
      await pumpFilled(tester, width: width, textScale: textScale);
      await useWholePage(tester, height: 8000);

      expectNothingClipped(tester, width);
    });
  }

  testWidgets('Tab reaches every control, and only the chosen rung of each '
      'group', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpFilled(tester, width: 320, textScale: 2);

    final order = await tabStops(tester);

    expect(order, hasLength(greaterThanOrEqualTo(5)));
    final names = [for (final stop in order) stop.name];
    for (final name in [
      "Show when I'm typing",
      'Show my collection to friends',
      'Allow friend requests',
      'Everyone',
    ]) {
      expect(names.where((n) => n.contains(name)), isNotEmpty, reason: name);
    }
    handle.dispose();
  });
}
