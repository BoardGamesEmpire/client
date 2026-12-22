import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linked_accounts/linked_accounts.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import 'support/fake_upstream_account_remote.dart';

const _offlineReason = 'Needs a connection to the server';

const _title = 'Linked accounts';
const _yours = 'Your accounts';
const _none = "You haven't linked any accounts.";
const _notOffered =
    "This server can't link accounts right now. A server admin has to turn on "
    'a DataGateway that can.';
const _linkHeading = 'Link a BoardGameGeek account';
const _unverifiedNote =
    'BoardGameGeek has no way to confirm an account is yours, so the link is '
    'marked unverified.';
const _passwordNote = 'This server never asks for your BoardGameGeek password.';
const _privateNote =
    'Details BoardGameGeek keeps private, such as the price you paid, when '
    'you got a game and where you keep it, are entered here instead.';
const _usernameLabel = 'BoardGameGeek username';
const _linking = 'Linking…';
const _waitNote = 'Linking can take up to a minute.';
const _linkFailedTitle = "The account wasn't linked";
const _unlinkFailedTitle = "The account wasn't unlinked";
const _unconfirmedTitle = "Couldn't confirm the change";
const _unconfirmed =
    "The server didn't answer. Check your connection, then open this page "
    'again to see your linked accounts.';
const _unknownUsername =
    'BoardGameGeek has no user with that name. Check the spelling.';
const _generic = 'Something went wrong. Try again.';
const _alreadyLinked =
    'You already have a BoardGameGeek account linked. Unlink it first.';
const _loadFailed = "Couldn't load your linked accounts";

final UpstreamAccount _bgg = accountFixture(
  displayName: 'BGFan',
  profileUrl: 'https://boardgamegeek.com/user/BGFan',
);
final UpstreamAccount _steam = accountFixture(
  upstream: UpstreamKeys.steam,
  externalId: '76561197960287930',
  verified: true,
  linkedAt: DateTime(2026, 11, 3, 12),
);

/// An instant whose day in UTC and day in local time differ, so a shown date
/// says which was asked for, whatever zone the test runs in. Its own fields
/// are the [utc] ones when [isUtc], else the [local] ones, so dropping a
/// conversion shows too.
class _ZonedInstant extends Fake implements DateTime {
  _ZonedInstant({
    required this.utc,
    required this.local,
    required this.isUtc,
  });

  final DateTime utc;
  final DateTime local;

  @override
  final bool isUtc;

  DateTime get _held => isUtc ? utc : local;

  @override
  int get year => _held.year;

  @override
  int get month => _held.month;

  @override
  int get day => _held.day;

  @override
  DateTime toUtc() => utc;

  @override
  DateTime toLocal() => local;
}

Widget _app(Widget home, {ThemeData? theme, bool offline = false}) =>
    MaterialApp(
      theme: theme ?? BgeTheme.light(),
      localizationsDelegates:
          LinkedAccountsLocalizations.localizationsDelegates,
      supportedLocales: LinkedAccountsLocalizations.supportedLocales,
      // Above the navigator, as the shell's host is, so a dialog reads it too.
      builder: (context, child) => BgeConnectivityScope(
        offline: offline,
        noticeShowing: offline,
        onlineOnlyReason: _offlineReason,
        child: child!,
      ),
      home: home,
    );

Finder _row(String upstream) =>
    find.byKey(LinkedAccountsScreen.rowKey(upstream));
Finder _unlink(String upstream) =>
    find.byKey(LinkedAccountsScreen.unlinkKey(upstream));
Finder _profile(String upstream) =>
    find.byKey(LinkedAccountsScreen.profileKey(upstream));

/// The page's one banner, whose key is new with each attempt.
Finder get _outcome => find.byType(BgeInlineBanner);

Finder get _submit => find.byKey(LinkedAccountsScreen.submitKey);
Finder get _policy => find.byKey(LinkedAccountsScreen.policyKey);
Finder get _username => find.descendant(
  of: find.byKey(LinkedAccountsScreen.usernameKey),
  matching: find.byType(TextField),
);

/// The text [text], inside the outcome.
Finder _inOutcome(String text) =>
    find.descendant(of: _outcome, matching: find.text(text));

/// [message] is in the outcome, which a screen reader hears as it arrives.
void expectAnnounced(WidgetTester tester, String message) {
  expect(_inOutcome(message), findsOneWidget);
  expect(
    tester.getSemantics(find.text(message)),
    isSemantics(isLiveRegion: true),
  );
}

/// Whether the Material button [finder] finds, or holds, would answer a press.
bool _enabled(WidgetTester tester, Finder finder) =>
    tester
        .widget<ButtonStyleButton>(
          find.descendant(
            of: finder,
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            matchRoot: true,
          ),
        )
        .onPressed !=
    null;

/// The focus node of the page's title.
FocusNode _titleFocus(WidgetTester tester) => tester
    .widget<Focus>(
      find.ancestor(of: find.text(_title), matching: find.byType(Focus)).first,
    )
    .focusNode!;

void main() {
  late FakeUpstreamAccountRemote remote;
  late List<String> openedPolicies;
  late List<Uri> openedLinks;

  setUp(() {
    remote = FakeUpstreamAccountRemote();
    openedPolicies = [];
    openedLinks = [];
  });

  LinkedAccountsScreen screen({String language = 'en-US'}) =>
      LinkedAccountsScreen(
        remote: remote,
        acceptLanguage: () => language,
        openPrivacyPolicy: openedPolicies.add,
        openLink: openedLinks.add,
      );

  /// Pumps the screen with its first read answered with [accounts].
  Future<void> pumpScreen(
    WidgetTester tester, {
    UpstreamAccounts? accounts,
    ThemeData? theme,
    bool offline = false,
  }) async {
    await tester.pumpWidget(_app(screen(), theme: theme, offline: offline));
    await tester.pump();
    remote.fetches.single.answer.complete(accounts ?? accountsFixture());
    await tester.pumpAndSettle();
  }

  /// Types [username] and presses the submit.
  Future<void> link(WidgetTester tester, String username) async {
    await tester.enterText(_username, username);
    await tester.pump();
    await tester.ensureVisible(_submit);
    await tester.tap(_submit);
    await tester.pump();
  }

  /// Fails the link that is out with [error]. Settles, unless the list is
  /// now being read again: the button spins until that is answered.
  Future<void> refuse(
    WidgetTester tester,
    UpstreamAccountRemoteException error,
  ) async {
    remote.links.last.answer.completeError(error);
    await tester.pump();
    if (remote.fetches.last.answer.isCompleted) await tester.pumpAndSettle();
  }

  Future<void> openConfirm(WidgetTester tester, String upstream) async {
    await tester.ensureVisible(_unlink(upstream));
    await tester.tap(_unlink(upstream));
    await tester.pumpAndSettle();
  }

  Future<void> confirmUnlink(WidgetTester tester, String upstream) async {
    await openConfirm(tester, upstream);
    await tester.tap(find.byKey(LinkedAccountsScreen.confirmUnlinkKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('LinkedAccountsScreen (#1051)', () {
    group('the list', () {
      testWidgets('reads with the locale, and says when there is no '
          'account', (tester) async {
        await pumpScreen(tester);

        expect(remote.fetches.single.argument, 'en-US');
        expect(find.text(_yours), findsOneWidget);
        expect(find.text(_none), findsOneWidget);
        expect(find.text(_notOffered), findsNothing);
        expect(find.text(_linkHeading), findsOneWidget);
      });

      testWidgets('with neither an account nor a way to link, says the server '
          "can't link", (tester) async {
        await pumpScreen(tester, accounts: accountsFixture(linkable: []));

        expect(find.text(_notOffered), findsOneWidget);
        expect(find.text(_linkHeading), findsNothing);
        expect(_submit, findsNothing);
      });

      testWidgets('a row names its upstream and account, and when it was '
          'linked, in local time', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(
            accounts: [
              accountFixture(
                upstream: UpstreamKeys.steam,
                externalId: '76561197960287930',
                verified: true,
                linkedAt: _ZonedInstant(
                  utc: DateTime.utc(2026, 11, 3, 23),
                  local: DateTime(2026, 11, 4, 8),
                  isUtc: true,
                ),
              ),
            ],
          ),
        );

        expect(
          find.descendant(of: _row('steam'), matching: find.text('Steam')),
          findsOneWidget,
        );
        expect(find.text('76561197960287930'), findsOneWidget);
        expect(find.text('Linked November 4, 2026'), findsOneWidget);
        expect(find.text(_none), findsNothing);
      });

      testWidgets('View profile opens the address of an account that has '
          'one', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_bgg, _steam]),
        );

        expect(_profile('steam'), findsNothing);
        expect(
          tester.getSemantics(_profile('boardgamegeek')),
          isSemantics(
            isButton: true,
            label: 'View profile of BGFan at BoardGameGeek',
          ),
        );
        await tester.tap(_profile('boardgamegeek'));

        expect(openedLinks, [
          Uri.parse('https://boardgamegeek.com/user/BGFan'),
        ]);
        handle.dispose();
      });

      testWidgets('an address that is not http is never offered', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(
            accounts: [accountFixture(profileUrl: 'javascript:alert(1)')],
          ),
        );

        expect(_profile('boardgamegeek'), findsNothing);
        expect(find.text('View profile'), findsNothing);
      });

      testWidgets('the unverified note is text, on an unverified row '
          'only', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_bgg, _steam]),
        );

        const note =
            "Unverified: BoardGameGeek can't confirm this account is yours.";
        expect(
          find.descendant(
            of: _row('boardgamegeek'),
            matching: find.text(note),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _row('steam'),
            matching: find.textContaining('Unverified'),
          ),
          findsNothing,
        );
      });

      testWidgets('a Steam account is listed and can be unlinked, and no Steam '
          'link is offered', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_steam], linkable: ['steam']),
        );

        expect(_row('steam'), findsOneWidget);
        expect(_submit, findsNothing);
        expect(find.byKey(LinkedAccountsScreen.usernameKey), findsNothing);
        expect(find.textContaining('Link a'), findsNothing);
        expect(find.text(_notOffered), findsNothing);

        await confirmUnlink(tester, 'steam');
        expect(remote.unlinks.single.argument, 'steam');
        remote.unlinks.single.answer.complete();
        await tester.pumpAndSettle();

        expect(_row('steam'), findsNothing);
        expect(_inOutcome('Unlinked your Steam account.'), findsOneWidget);
      });

      testWidgets('an unknown upstream can be unlinked, and its key is never '
          'shown', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          accounts: accountsFixture(
            accounts: [accountFixture(upstream: 'newsite')],
          ),
        );
        void expectNoKey() {
          expect(find.textContaining('newsite'), findsNothing);
          expect(
            find.semantics.byLabel(RegExp('newsite')),
            findsNothing,
          );
        }

        expect(
          find.descendant(
            of: _row('newsite'),
            matching: find.text('Another site'),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(_unlink('newsite')),
          isSemantics(label: 'Unlink another site'),
        );
        expectNoKey();

        await openConfirm(tester, 'newsite');
        expect(
          find.text('Unlink your account at another site?'),
          findsOneWidget,
        );
        expectNoKey();
        await tester.tap(find.byKey(LinkedAccountsScreen.confirmUnlinkKey));
        await tester.pump();
        remote.unlinks.single.answer.complete();
        await tester.pumpAndSettle();

        expect(remote.unlinks.single.argument, 'newsite');
        expect(
          _inOutcome('Unlinked your account at another site.'),
          findsOneWidget,
        );
        expectNoKey();
        handle.dispose();
      });
    });

    group('the link form', () {
      testWidgets('shows the three notes before the field, and the policy link '
          'and its date above the button', (tester) async {
        await pumpScreen(tester);
        double top(Finder finder) => tester.getTopLeft(finder).dy;

        final field = find.byKey(LinkedAccountsScreen.usernameKey);
        final order = [
          find.text(_linkHeading),
          find.text(_unverifiedNote),
          find.text(_passwordNote),
          find.text(_privateNote),
          field,
          _policy,
          find.text('Last changed November 18, 2026'),
          _submit,
        ];

        for (var i = 1; i < order.length; i++) {
          expect(
            top(order[i - 1]),
            lessThan(top(order[i])),
            reason: '${order[i - 1]} is above ${order[i]}',
          );
        }
      });

      testWidgets('the field takes a username as it is typed, with no '
          'autofill', (tester) async {
        await pumpScreen(tester);

        final field = tester.widget<TextField>(_username);
        expect(field.autocorrect, isFalse);
        expect(field.enableSuggestions, isFalse);
        expect(field.textInputAction, TextInputAction.done);
        expect(field.autofillHints ?? const <String>[], isEmpty);
        expect(field.decoration?.labelText, _usernameLabel);
      });

      testWidgets('the policy date is the UTC one', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(
            policyUpdatedAt: _ZonedInstant(
              utc: DateTime.utc(2026, 11, 18),
              local: DateTime(2026, 11, 17, 19),
              isUtc: false,
            ),
          ),
        );

        expect(find.text('Last changed November 18, 2026'), findsOneWidget);
      });

      testWidgets('the policy link opens the address the list answered', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(policyUrl: '/api/elsewhere/policy'),
        );

        await tester.ensureVisible(_policy);
        await tester.tap(_policy);

        expect(openedPolicies, ['/api/elsewhere/policy']);
      });

      testWidgets('no policy link for an address on another host', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(policyUrl: '//x.test/p'),
        );

        expect(_policy, findsNothing);
        expect(find.text('Privacy policy'), findsNothing);
        expect(find.textContaining('Last changed'), findsNothing);
        expect(_submit, findsOneWidget);
      });

      for (final (name, typed, message) in [
        ('empty', '   ', 'Enter your BoardGameGeek username.'),
        ('too long', 'a' * 65, 'Use 64 characters or fewer.'),
        (
          'holding a NUL',
          'BG\u{0}Fan',
          'Remove the hidden character from the username.',
        ),
      ]) {
        testWidgets('a username that is $name is refused, and nothing is '
            'sent', (tester) async {
          await pumpScreen(tester);

          await link(tester, typed);
          await tester.pumpAndSettle();

          // Drawn under the field, and said by its live region.
          expect(find.text(message), findsWidgets);
          expect(remote.links, isEmpty);
          expect(
            tester.widget<TextField>(_username).focusNode!.hasFocus,
            isTrue,
          );
        });
      }

      testWidgets("the keyboard's done submits", (tester) async {
        await pumpScreen(tester);

        await tester.enterText(_username, 'bgfan');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();

        expect(remote.links.single.argument, 'bgfan');
      });

      testWidgets('shows the name BoardGameGeek uses', (tester) async {
        await pumpScreen(tester);

        await link(tester, 'bgfan');
        remote.links.single.answer.complete(_bgg);
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: _row('boardgamegeek'),
            matching: find.text('BGFan'),
          ),
          findsOneWidget,
        );
        expect(_inOutcome('Linked BGFan at BoardGameGeek.'), findsOneWidget);
        expect(_submit, findsNothing);
        expect(find.byKey(LinkedAccountsScreen.usernameKey), findsNothing);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
      });

      testWidgets('says how long a link can take before the press, above the '
          'button, and nothing moves as it goes out', (tester) async {
        await pumpScreen(tester);
        final note = find.text(_waitNote);
        await tester.ensureVisible(_submit);
        await tester.pumpAndSettle();
        final noteBefore = tester.getRect(note);
        final buttonBefore = tester.getRect(_submit);
        expect(noteBefore.bottom, lessThanOrEqualTo(buttonBefore.top));

        await link(tester, 'bgfan');
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.getRect(note), noteBefore);
        expect(tester.getRect(_submit), buttonBefore);
        remote.links.single.answer.complete(_bgg);
        await tester.pumpAndSettle();
      });

      testWidgets('while linking, the field is read-only and says how long it '
          'can take, and Unlink is disabled', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_steam]),
        );

        await link(tester, 'bgfan');

        expect(tester.widget<TextField>(_username).readOnly, isTrue);
        expect(tester.widget<TextField>(_username).enabled, isNot(isFalse));
        expect(find.text(_linking), findsOneWidget);
        expect(find.text(_waitNote), findsOneWidget);
        expect(_enabled(tester, _submit), isFalse);
        expect(_enabled(tester, _unlink('steam')), isFalse);
        // The policy can still be read.
        expect(_enabled(tester, _policy), isTrue);
        handle.dispose();
        remote.links.single.answer.complete(_bgg);
        await tester.pumpAndSettle();
      });
    });

    group('outcomes', () {
      for (final (name, error, title, message) in [
        (
          'unknownUsername',
          const UpstreamAccountUnknownUsernameException('no'),
          _linkFailedTitle,
          _unknownUsername,
        ),
        (
          'throttled with a wait',
          const UpstreamAccountThrottledException(
            'slow',
            retryAfter: Duration(milliseconds: 29001),
          ),
          _linkFailedTitle,
          'BoardGameGeek is getting too many requests. Try again in 30 '
              'seconds.',
        ),
        (
          'throttled with none',
          const UpstreamAccountThrottledException('slow'),
          _linkFailedTitle,
          'BoardGameGeek is getting too many requests. Try again later.',
        ),
        (
          'unreachable',
          const UpstreamAccountUnreachableException('gone'),
          _linkFailedTitle,
          "BoardGameGeek couldn't be reached, or took too long to answer. Try "
              'again later.',
        ),
        (
          'forbidden',
          const UpstreamAccountForbiddenException('no'),
          _linkFailedTitle,
          'Only a registered user who is signed in can link an account.',
        ),
      ]) {
        testWidgets('each refusal has its own words: $name', (tester) async {
          await pumpScreen(tester);
          await link(tester, 'bgfan');

          await refuse(tester, error);

          expect(_inOutcome(title), findsOneWidget);
          expect(_inOutcome(message), findsOneWidget);
          // On the form's action, which a refused link leaves in place.
          expect(
            find.descendant(
              of: find.byType(BgeFormActions),
              matching: _outcome,
            ),
            findsOneWidget,
          );
        });
      }

      for (final (name, error, message) in [
        (
          'notLinkable',
          const UpstreamAccountNotLinkableException('off'),
          'No DataGateway on this server can look up BoardGameGeek accounts. A '
              'server admin has to turn one on.',
        ),
        (
          'alreadyLinked',
          const UpstreamAccountAlreadyLinkedException('there'),
          _alreadyLinked,
        ),
      ]) {
        testWidgets('each refusal has its own words: $name', (tester) async {
          await pumpScreen(tester);
          await link(tester, 'bgfan');

          await refuse(tester, error);
          remote.fetches.last.answer.complete(
            accountsFixture(
              accounts: [if (name == 'alreadyLinked') _bgg],
              linkable: [if (name == 'alreadyLinked') 'boardgamegeek'],
            ),
          );
          await tester.pumpAndSettle();

          expect(_inOutcome(_linkFailedTitle), findsOneWidget);
          expect(_inOutcome(message), findsOneWidget);
        });
      }

      testWidgets('each refusal has its own words: generic', (tester) async {
        await pumpScreen(tester);
        await link(tester, 'bgfan');

        await refuse(
          tester,
          const UpstreamAccountTransientException('down'),
        );
        remote.fetches.last.answer.complete(accountsFixture());
        await tester.pumpAndSettle();

        expect(_inOutcome(_linkFailedTitle), findsOneWidget);
        expect(_inOutcome(_generic), findsOneWidget);
      });

      testWidgets('each refusal has its own words: unconfirmed', (
        tester,
      ) async {
        await pumpScreen(tester);
        await link(tester, 'bgfan');

        await refuse(
          tester,
          const UpstreamAccountTransientException('down'),
        );
        remote.fetches.last.answer.completeError(
          const UpstreamAccountTransientException('down'),
        );
        await tester.pumpAndSettle();

        expect(_inOutcome(_unconfirmedTitle), findsOneWidget);
        expect(_inOutcome(_unconfirmed), findsOneWidget);
      });

      testWidgets('alreadyLinked shows its banner at the top once the form has '
          'gone', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester);
        await link(tester, 'bgfan');
        await refuse(
          tester,
          const UpstreamAccountAlreadyLinkedException('there'),
        );

        remote.fetches.last.answer.complete(
          accountsFixture(accounts: [_bgg]),
        );
        await tester.pumpAndSettle();

        expect(_submit, findsNothing);
        expect(find.byType(BgeFormActions), findsNothing);
        expect(
          tester.getRect(_outcome).bottom,
          lessThanOrEqualTo(tester.getRect(find.text(_yours)).top),
        );
        expectAnnounced(tester, _alreadyLinked);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
        handle.dispose();
      });

      testWidgets('the same refusal twice is announced twice, even when the '
          'second comes before a frame shows the link going out', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester);
        await link(tester, 'bgfan');
        const error = UpstreamAccountUnknownUsernameException('no');
        await refuse(tester, error);
        expectAnnounced(tester, _unknownUsername);
        final first = tester.getSemantics(find.text(_unknownUsername)).id;

        await tester.ensureVisible(_submit);
        await tester.tap(_submit);
        await tester.idle();
        expect(remote.links, hasLength(2));
        remote.links.last.answer.completeError(error);
        await tester.idle();
        await tester.pumpAndSettle();

        expectAnnounced(tester, _unknownUsername);
        // A live region is read again only as a new node, or with new words.
        expect(
          tester.getSemantics(find.text(_unknownUsername)).id,
          isNot(first),
        );
        handle.dispose();
      });

      testWidgets('editing the username retires a link failure', (
        tester,
      ) async {
        await pumpScreen(tester);
        await link(tester, 'bgfan');
        await refuse(
          tester,
          const UpstreamAccountUnknownUsernameException('no'),
        );
        expect(_outcome, findsOneWidget);

        await tester.enterText(_username, 'bgfa');
        await tester.pumpAndSettle();

        expect(_outcome, findsNothing);
      });

      testWidgets("editing the username leaves an unlink's banner", (
        tester,
      ) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_steam]),
        );
        await confirmUnlink(tester, 'steam');
        remote.unlinks.single.answer.completeError(
          const UpstreamAccountForbiddenException('no'),
        );
        await tester.pumpAndSettle();
        expect(_inOutcome(_unlinkFailedTitle), findsOneWidget);
        expect(_inOutcome(_generic), findsOneWidget);

        await tester.ensureVisible(_username);
        await tester.enterText(_username, 'bgfan');
        await tester.pumpAndSettle();

        expect(_inOutcome(_unlinkFailedTitle), findsOneWidget);
      });

      testWidgets('an unlink that nothing confirms says so', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_steam]),
        );
        await confirmUnlink(tester, 'steam');
        remote.unlinks.single.answer.completeError(
          const UpstreamAccountTransientException('down'),
        );
        await tester.pump();
        remote.fetches.last.answer.completeError(
          const UpstreamAccountTransientException('down'),
        );
        await tester.pumpAndSettle();

        expect(_inOutcome(_unconfirmedTitle), findsOneWidget);
        expect(_inOutcome(_unconfirmed), findsOneWidget);
      });

      testWidgets('a one-second wait reads "1 second"', (tester) async {
        await pumpScreen(tester);
        await link(tester, 'bgfan');

        await refuse(
          tester,
          const UpstreamAccountThrottledException(
            'slow',
            retryAfter: Duration(milliseconds: 400),
          ),
        );

        expect(
          _inOutcome(
            'BoardGameGeek is getting too many requests. Try again in 1 '
            'second.',
          ),
          findsOneWidget,
        );
      });

      testWidgets('Dismiss retires the banner and hands focus to the '
          'title', (tester) async {
        await pumpScreen(tester);
        await link(tester, 'bgfan');
        remote.links.single.answer.complete(_bgg);
        await tester.pumpAndSettle();

        final dismiss = Focus.of(tester.element(find.text('Dismiss')))
          ..requestFocus();
        await tester.pump();
        expect(dismiss.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(_outcome, findsNothing);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
      });
    });

    group('unlink', () {
      testWidgets('asks first, says the sync history goes, and Cancel sends '
          'nothing', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_bgg]),
        );

        await openConfirm(tester, 'boardgamegeek');

        expect(
          find.text('Unlink your BoardGameGeek account?'),
          findsOneWidget,
        );
        expect(
          find.text(
            'This deletes the link and its sync history from this server. '
            'Games already in your collection stay, and nothing changes at '
            'BoardGameGeek.',
          ),
          findsOneWidget,
        );
        routeNameNode(tester, 'Unlink your BoardGameGeek account?');

        await tester.tap(find.byKey(LinkedAccountsScreen.cancelUnlinkKey));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(remote.unlinks, isEmpty);
        expect(_row('boardgamegeek'), findsOneWidget);
        handle.dispose();
      });

      testWidgets('of the focused row hands focus to the title, and the form '
          'comes back', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_bgg]),
        );
        expect(_submit, findsNothing);
        final unlinkFocus =
            tester
                  .widget<ButtonStyleButton>(_unlink('boardgamegeek'))
                  .focusNode!
              ..requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(LinkedAccountsScreen.confirmUnlinkKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        // The pressed Unlink keeps focus while its unlink is out.
        expect(unlinkFocus.hasPrimaryFocus, isTrue);
        expect(find.text('Unlinking…'), findsOneWidget);

        remote.unlinks.single.answer.complete();
        await tester.pumpAndSettle();

        expect(_row('boardgamegeek'), findsNothing);
        expect(_submit, findsOneWidget);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
      });
    });

    group('offline', () {
      testWidgets('Link and Unlink are disabled with one note', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_steam]),
          offline: true,
        );

        expect(_enabled(tester, _submit), isFalse);
        expect(_enabled(tester, _unlink('steam')), isFalse);
        expect(
          tester.getSemantics(_unlink('steam')),
          isSemantics(hint: _offlineReason, isEnabled: false),
        );
        expect(
          tester.getSemantics(_submit),
          isSemantics(hint: _offlineReason, isEnabled: false),
        );
        expect(find.text(_offlineReason), findsOneWidget);

        // Nor does the keyboard's done send anything.
        await tester.enterText(_username, 'bgfan');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(remote.links, isEmpty);
        handle.dispose();
      });

      testWidgets('online, there is no note', (tester) async {
        await pumpScreen(
          tester,
          accounts: accountsFixture(accounts: [_steam]),
        );

        expect(find.text(_offlineReason), findsNothing);
        expect(_enabled(tester, _submit), isTrue);
        expect(_enabled(tester, _unlink('steam')), isTrue);
      });
    });

    group('loading', () {
      testWidgets('while loading, a spinner says what is loading', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(_app(screen()));
        await tester.pump();

        expect(
          find.semantics.byLabel('Loading your linked accounts'),
          findsOne,
        );

        remote.fetches.single.answer.complete(accountsFixture());
        await tester.pumpAndSettle();
        expect(find.byType(BgeLoadingState), findsNothing);
        handle.dispose();
      });

      testWidgets('a failed load offers Try again, which loads again with '
          'focus on the title', (tester) async {
        await tester.pumpWidget(_app(screen()));
        await tester.pump();
        remote.fetches.single.answer.completeError(
          const UpstreamAccountTransientException('down'),
        );
        await tester.pumpAndSettle();
        expect(find.text(_loadFailed), findsOneWidget);
        expect(
          find.text('Check your connection and try again.'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(LinkedAccountsScreen.retryKey));
        await tester.pump();
        remote.fetches.last.answer.complete(accountsFixture());
        await tester.pumpAndSettle();

        expect(remote.fetches, hasLength(2));
        expect(find.byType(BgeErrorState), findsNothing);
        expect(find.text(_none), findsOneWidget);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
      });
    });

    // The app pushes the policy on the root navigator, over the shell whose
    // own navigator holds this page, which stays the current one there.
    for (final nested in [false, true]) {
      final where = nested ? 'over the navigator holding it' : 'over this one';

      /// Pumps the screen with its first read answered with [accounts], on a
      /// navigator of its own when [nested], and answers the navigator a page
      /// pushed over it goes on.
      Future<NavigatorState> pumpUnderNavigator(
        WidgetTester tester,
        UpstreamAccounts accounts,
      ) async {
        final root = GlobalKey<NavigatorState>();
        final page = screen();
        await tester.pumpWidget(
          MaterialApp(
            theme: BgeTheme.light(),
            navigatorKey: root,
            localizationsDelegates:
                LinkedAccountsLocalizations.localizationsDelegates,
            supportedLocales: LinkedAccountsLocalizations.supportedLocales,
            home: nested
                ? BgeOuterRoute(
                    child: Navigator(
                      onGenerateRoute: (_) =>
                          MaterialPageRoute<void>(builder: (_) => page),
                    ),
                  )
                : page,
          ),
        );
        await tester.pump();
        remote.fetches.single.answer.complete(accounts);
        await tester.pumpAndSettle();
        return root.currentState!;
      }

      /// Pushes a page with a control that takes the focus, and answers its
      /// node.
      Future<FocusNode> cover(
        WidgetTester tester,
        NavigatorState navigator,
      ) async {
        final over = FocusNode(debugLabel: 'the page over');
        addTearDown(over.dispose);
        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: TextButton(
                autofocus: true,
                focusNode: over,
                onPressed: () {},
                child: const Text('over'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(over.hasPrimaryFocus, isTrue);
        return over;
      }

      testWidgets('a link that ends under a page pushed $where hands the '
          'title the focus on Back', (tester) async {
        final navigator = await pumpUnderNavigator(tester, accountsFixture());
        await link(tester, 'bgfan');
        final over = await cover(tester, navigator);

        remote.links.single.answer.complete(_bgg);
        await tester.pump();
        await tester.pump();
        // The page over keeps what it holds.
        expect(over.hasPrimaryFocus, isTrue);

        navigator.pop();
        await tester.pumpAndSettle();

        expect(_submit, findsNothing);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
      });

      testWidgets('an unlink that ends under a page pushed $where hands the '
          'title the focus on Back', (tester) async {
        final navigator = await pumpUnderNavigator(
          tester,
          accountsFixture(accounts: [_steam]),
        );
        final unlink =
            tester.widget<ButtonStyleButton>(_unlink('steam')).focusNode!
              ..requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(LinkedAccountsScreen.confirmUnlinkKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(unlink.hasPrimaryFocus, isTrue);
        await cover(tester, navigator);

        remote.unlinks.single.answer.complete();
        await tester.pump();
        await tester.pump();
        navigator.pop();
        await tester.pumpAndSettle();

        expect(_row('steam'), findsNothing);
        expect(_titleFocus(tester).hasPrimaryFocus, isTrue);
      });

      testWidgets('a link that ends under a page pushed $where leaves a '
          'control that stays its focus', (tester) async {
        final navigator = await pumpUnderNavigator(
          tester,
          accountsFixture(
            accounts: [
              accountFixture(
                upstream: UpstreamKeys.steam,
                profileUrl: 'https://steamcommunity.com/id/x',
              ),
            ],
          ),
        );
        await link(tester, 'bgfan');
        final node = Focus.of(tester.element(find.text('View profile')))
          ..requestFocus();
        await tester.pump();
        await cover(tester, navigator);

        remote.links.single.answer.complete(_bgg);
        await tester.pump();
        await tester.pump();
        navigator.pop();
        await tester.pumpAndSettle();

        expect(node.hasPrimaryFocus, isTrue);
      });
    }

    testWidgets('a read after a change of language asks in the new one', (
      tester,
    ) async {
      await tester.pumpWidget(_app(screen(language: 'en')));
      await tester.pump();
      remote.fetches.single.answer.completeError(
        const UpstreamAccountTransientException('down'),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(_app(screen(language: 'de')));
      await tester.tap(find.byKey(LinkedAccountsScreen.retryKey));
      await tester.pump();

      expect([for (final read in remote.fetches) read.argument], ['en', 'de']);
      remote.fetches.last.answer.complete(accountsFixture());
      await tester.pumpAndSettle();
    });

    testWidgets('closes its bloc as the route pops', (tester) async {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => screen()),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final bloc = tester
          .widget<BlocBuilder<LinkedAccountsBloc, LinkedAccountsState>>(
            find.byType(
              BlocBuilder<LinkedAccountsBloc, LinkedAccountsState>,
            ),
          )
          .bloc!;
      expect(bloc.isClosed, isFalse);

      Navigator.of(tester.element(find.byType(LinkedAccountsScreen))).pop();
      await tester.pump();

      expect(find.byType(LinkedAccountsScreen), findsOneWidget);
      expect(bloc.isClosed, isTrue);
      await tester.pumpAndSettle();
    });

    group('accessibility audit', () {
      Future<void> Function(WidgetTester, ThemeData) loaded(
        UpstreamAccounts Function() accounts,
      ) =>
          (tester, theme) => pumpScreen(
            tester,
            theme: theme,
            accounts: accounts(),
          );

      // The page runs past the fold at 320dp and 2.0 text, so each loaded
      // state is audited in a view tall enough to hold it whole.
      Future<void> wholePage(WidgetTester tester) async {
        await useWholePage(tester);
        expect(find.text(_yours), findsOneWidget);
        expectWholePage(tester);
      }

      auditScreen(
        'LinkedAccountsScreen empty, with the form, whole page',
        pump: loaded(accountsFixture),
        arrange: wholePage,
      );

      auditScreen(
        'LinkedAccountsScreen with one unverified account, whole page',
        pump: loaded(() => accountsFixture(accounts: [_bgg])),
        arrange: wholePage,
      );

      auditScreen(
        'LinkedAccountsScreen with a failure, whole page',
        pump: (tester, theme) async {
          await pumpScreen(tester, theme: theme);
          await link(tester, 'bgfan');
          await refuse(
            tester,
            const UpstreamAccountUnknownUsernameException('no'),
          );
        },
        arrange: (tester) async {
          await wholePage(tester);
          expect(_outcome, findsOneWidget);
        },
      );

      auditScreen(
        'LinkedAccountsScreen loading',
        pump: (tester, theme) =>
            tester.pumpWidget(_app(screen(), theme: theme)),
        // The spinner never settles.
        settle: false,
      );

      auditScreen(
        'LinkedAccountsScreen load failed',
        pump: (tester, theme) async {
          await tester.pumpWidget(_app(screen(), theme: theme));
          await tester.pump();
          remote.fetches.single.answer.completeError(
            const UpstreamAccountTransientException('down'),
          );
        },
        arrange: (tester) async {
          await tester.pumpAndSettle();
          expect(find.text(_loadFailed), findsOneWidget);
        },
      );
    });
  });
}
