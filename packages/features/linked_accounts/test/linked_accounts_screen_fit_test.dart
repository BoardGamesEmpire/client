import 'package:bge_test_support/platform_fonts.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:linked_accounts/linked_accounts.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

import 'support/fake_upstream_account_remote.dart';

// In a file of its own: the faces loaded here stay for the whole file.

const _title = 'Linked accounts';
const _usernameLabel = 'BoardGameGeek username';
final String _name = 'W' * 64;

void main() {
  setUpAll(() async {
    await loadDisplayFont();
    await loadPlatformLabelFont();
  });

  late FakeUpstreamAccountRemote remote;

  setUp(() => remote = FakeUpstreamAccountRemote());

  /// Pumps the screen [width] wide at [textScale], over one account with a
  /// 64-character name and the link form, with as long a username typed.
  Future<void> pumpFilled(
    WidgetTester tester, {
    required double width,
    required double textScale,
  }) async {
    useViewSize(tester, Size(width, 800));
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates:
            LinkedAccountsLocalizations.localizationsDelegates,
        supportedLocales: LinkedAccountsLocalizations.supportedLocales,
        home: LinkedAccountsScreen(
          remote: remote,
          acceptLanguage: () => 'en',
          openPrivacyPolicy: (_) {},
          openLink: (_) {},
        ),
      ),
    );
    await tester.pump();
    remote.fetches.single.answer.complete(
      accountsFixture(
        accounts: [
          accountFixture(
            upstream: UpstreamKeys.steam,
            externalId: _name,
            profileUrl: 'https://steamcommunity.com/id/x',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(LinkedAccountsScreen.usernameKey),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, _name);
    await tester.pumpAndSettle();
  }

  /// Every line of text is shown whole, and within [width].
  void expectNothingClipped(WidgetTester tester, double width) {
    expect(tester.takeException(), isNull);
    expect(find.text(_title), findsOneWidget);
    for (final paragraph
        in tester.allRenderObjects.whereType<RenderParagraph>()) {
      final text = paragraph.text.toPlainText();
      // BgeTextField's Material label is one line, in every form. Its whole
      // text is still the field's name.
      if (text == _usernameLabel) continue;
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

  testWidgets('a 64-character name at 320dp and 2.0 text clips nothing, and '
      'Tab reaches every control', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpFilled(tester, width: 320, textScale: 2);

    expectNothingClipped(tester, 320);
    await expectTraversable(
      tester,
      expectedOrder: [
        'View profile of $_name at Steam',
        'Unlink Steam',
        _usernameLabel,
        'Privacy policy',
        'Link account',
      ],
    );
    handle.dispose();
  });

  for (final (width, textScale) in [
    (320.0, 1.0),
    (360.0, 1.0),
    (390.0, 1.3),
    (320.0, 2.0),
  ]) {
    testWidgets('a link that is out clips nothing and keeps the button its '
        'size at ${width.toInt()}dp and $textScale text', (tester) async {
      await pumpFilled(tester, width: width, textScale: textScale);
      final submit = find.byKey(LinkedAccountsScreen.submitKey);
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      final resting = tester.getSize(submit);

      await tester.tap(submit);
      // The spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(remote.links, hasLength(1));
      expectNothingClipped(tester, width);
      expect(tester.getSize(submit), resting);
    });
  }
}
