import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linked_accounts/linked_accounts.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import 'support/fake_upstream_account_remote.dart';

final UpstreamAccount _bgg = accountFixture();
final UpstreamAccount _steam = accountFixture(
  upstream: UpstreamKeys.steam,
  externalId: '76561197960287930',
  verified: true,
);

const _transient = UpstreamAccountTransientException('down');
const _permanent = UpstreamAccountPermanentException('odd', statusCode: 400);

void main() {
  late FakeUpstreamAccountRemote remote;
  late LinkedAccountsBloc bloc;

  setUp(() {
    remote = FakeUpstreamAccountRemote();
    bloc = LinkedAccountsBloc(remote: remote, acceptLanguage: () => 'de-DE');
  });

  tearDown(() => bloc.close());

  /// Lets the bloc take the events added and the answers completed.
  Future<void> settle() => pumpEventQueue();

  Future<void> add(LinkedAccountsEvent event) async {
    bloc.add(event);
    await settle();
  }

  Future<void> answerFetch(UpstreamAccounts accounts) async {
    remote.fetches.last.answer.complete(accounts);
    await settle();
  }

  Future<void> failFetch() async {
    remote.fetches.last.answer.completeError(_transient);
    await settle();
  }

  Future<void> failLink(UpstreamAccountRemoteException error) async {
    remote.links.last.answer.completeError(error);
    await settle();
  }

  Future<void> failUnlink(UpstreamAccountRemoteException error) async {
    remote.unlinks.last.answer.completeError(error);
    await settle();
  }

  /// A bloc whose first read has answered [accounts].
  Future<void> load(UpstreamAccounts accounts) async {
    await add(const LinkedAccountsRequested());
    await answerFetch(accounts);
  }

  group('reading', () {
    test('a read sends the locale and ends loaded', () async {
      final accounts = accountsFixture(accounts: [_steam]);

      await add(const LinkedAccountsRequested());
      expect(bloc.state.status, LinkedAccountsStatus.loading);
      await answerFetch(accounts);

      expect(remote.fetches.single.argument, 'de-DE');
      expect(bloc.state.status, LinkedAccountsStatus.loaded);
      expect(bloc.state.accounts, accounts);
    });

    test('a failed first read ends loadFailed, and a retry loads', () async {
      await add(const LinkedAccountsRequested());
      await failFetch();
      expect(bloc.state.status, LinkedAccountsStatus.loadFailed);

      await add(const LinkedAccountsRequested());
      expect(bloc.state.status, LinkedAccountsStatus.loading);
      await answerFetch(accountsFixture());

      expect(bloc.state.status, LinkedAccountsStatus.loaded);
      expect(remote.fetches, hasLength(2));
    });

    test('a second read while one is out is dropped', () async {
      await add(const LinkedAccountsRequested());
      await add(const LinkedAccountsRequested());

      expect(remote.fetches, hasLength(1));
      await answerFetch(accountsFixture());
    });
  });

  group('canLinkBoardGameGeek needs the server to offer it and no account '
      'there', () {
    for (final (label, linkable, accounts, expected) in [
      (
        'offered, no account',
        ['boardgamegeek'],
        <UpstreamAccount>[],
        true,
      ),
      ('offered, an account', ['boardgamegeek'], [_bgg], false),
      ('not offered, no account', ['steam'], <UpstreamAccount>[], false),
      ('not offered, an account', <String>[], [_bgg], false),
    ]) {
      test(label, () async {
        await load(accountsFixture(accounts: accounts, linkable: linkable));

        expect(bloc.state.canLinkBoardGameGeek, expected);
      });
    }

    test('nothing can be linked before the list is read', () {
      expect(bloc.state.canLinkBoardGameGeek, isFalse);
    });
  });

  group('a link', () {
    Future<void> link() => add(const BoardGameGeekLinkRequested('bgfan'));

    test('that succeeds puts the account in the list, with no second '
        'request', () async {
      await load(accountsFixture(accounts: [_steam]));
      await link();
      expect(bloc.state.linking, isTrue);
      expect(remote.links.single.argument, 'bgfan');

      remote.links.single.answer.complete(_bgg);
      await settle();

      expect(bloc.state.linking, isFalse);
      expect(bloc.state.accounts!.upstreamAccounts, [_steam, _bgg]);
      expect(bloc.state.outcome, AccountLinked(_bgg));
      expect(remote.fetches, hasLength(1));
    });

    test('that succeeds replaces an account held for the upstream', () async {
      final old = accountFixture(externalId: 'Old');
      await load(accountsFixture(accounts: [old]));
      await link();

      remote.links.single.answer.complete(_bgg);
      await settle();

      expect(bloc.state.accounts!.upstreamAccounts, [_bgg]);
    });

    for (final (label, error, reason, retryAfter) in [
      (
        'an unknown username',
        const UpstreamAccountUnknownUsernameException('no'),
        LinkFailureReason.unknownUsername,
        null,
      ),
      (
        'a throttle',
        const UpstreamAccountThrottledException(
          'slow',
          retryAfter: Duration(seconds: 30),
        ),
        LinkFailureReason.throttled,
        const Duration(seconds: 30),
      ),
      (
        'an unreachable upstream',
        const UpstreamAccountUnreachableException('gone'),
        LinkFailureReason.unreachable,
        null,
      ),
      (
        'a forbidden caller',
        const UpstreamAccountForbiddenException('no'),
        LinkFailureReason.forbidden,
        null,
      ),
    ]) {
      test('refused for $label leaves the list, with no second '
          'request', () async {
        final accounts = accountsFixture(accounts: [_steam]);
        await load(accounts);
        await link();

        await failLink(error);

        expect(bloc.state.linking, isFalse);
        expect(bloc.state.accounts, accounts);
        expect(
          bloc.state.outcome,
          AccountLinkFailed(reason, retryAfter: retryAfter),
        );
        expect(remote.fetches, hasLength(1));
      });
    }

    for (final (label, error, reason) in [
      (
        'not linkable',
        const UpstreamAccountNotLinkableException('off'),
        LinkFailureReason.notLinkable,
      ),
      (
        'already linked',
        const UpstreamAccountAlreadyLinkedException('there'),
        LinkFailureReason.alreadyLinked,
      ),
    ]) {
      test('refused as $label reads the list again', () async {
        await load(accountsFixture());
        await link();
        await failLink(error);
        expect(bloc.state.linking, isTrue);
        final read = accountsFixture(accounts: [_bgg]);

        await answerFetch(read);

        expect(bloc.state.linking, isFalse);
        expect(bloc.state.status, LinkedAccountsStatus.loaded);
        expect(bloc.state.accounts, read);
        expect(bloc.state.outcome, AccountLinkFailed(reason));
        expect(remote.fetches, hasLength(2));
      });

      test('refused as $label says so though the re-read fails', () async {
        final accounts = accountsFixture();
        await load(accounts);
        await link();
        await failLink(error);

        await failFetch();

        expect(bloc.state.linking, isFalse);
        expect(bloc.state.status, LinkedAccountsStatus.loaded);
        expect(bloc.state.accounts, accounts);
        expect(bloc.state.outcome, AccountLinkFailed(reason));
        expect(remote.fetches, hasLength(2));
      });
    }

    for (final (label, error) in [
      ('transient', _transient),
      ('permanent', _permanent),
    ]) {
      test('a $label failure, with the account there, is a link', () async {
        await load(accountsFixture());
        await link();
        await failLink(error);
        final read = accountsFixture(accounts: [_bgg]);

        await answerFetch(read);

        expect(bloc.state.linking, isFalse);
        expect(bloc.state.accounts, read);
        expect(bloc.state.outcome, AccountLinked(_bgg));
        expect(remote.fetches, hasLength(2));
      });

      test('a $label failure, with no account there, is generic', () async {
        await load(accountsFixture());
        await link();
        await failLink(error);

        await answerFetch(accountsFixture(accounts: [_steam]));

        expect(bloc.state.linking, isFalse);
        expect(bloc.state.accounts!.upstreamAccounts, [_steam]);
        expect(
          bloc.state.outcome,
          const AccountLinkFailed(LinkFailureReason.generic),
        );
        expect(remote.fetches, hasLength(2));
      });

      test('a $label failure, with a failed re-read, is unconfirmed', () async {
        final accounts = accountsFixture();
        await load(accounts);
        await link();
        await failLink(error);

        await failFetch();

        expect(bloc.state.linking, isFalse);
        expect(bloc.state.status, LinkedAccountsStatus.loaded);
        expect(bloc.state.accounts, accounts);
        expect(
          bloc.state.outcome,
          const AccountLinkFailed(LinkFailureReason.unconfirmed),
        );
        expect(remote.fetches, hasLength(2));
      });
    }

    test('a lost link answer shows the account', () async {
      await load(accountsFixture());
      await link();
      // The server linked, and its answer never came back.
      await failLink(_transient);

      await answerFetch(accountsFixture(accounts: [_bgg]));

      expect(bloc.state.accounts!.upstreamAccounts, [_bgg]);
      expect(bloc.state.outcome, AccountLinked(_bgg));
      expect(bloc.state.canLinkBoardGameGeek, isFalse);
    });

    test('clears the outcome of the write before it', () async {
      await load(accountsFixture());
      await link();
      await failLink(const UpstreamAccountUnknownUsernameException('no'));

      await link();

      expect(bloc.state.outcome, isNull);
      remote.links.last.answer.complete(_bgg);
      await settle();
    });
  });

  group('an unlink', () {
    Future<void> unlink() => add(LinkedAccountUnlinkRequested(_bgg));

    for (final (label, succeed) in [
      ('that succeeds', true),
      ('of an account already gone', false),
    ]) {
      test('$label drops the account, with no second request', () async {
        await load(accountsFixture(accounts: [_bgg, _steam]));
        await unlink();
        expect(bloc.state.unlinking, UpstreamKeys.boardGameGeek);
        expect(remote.unlinks.single.argument, UpstreamKeys.boardGameGeek);

        if (succeed) {
          remote.unlinks.single.answer.complete();
          await settle();
        } else {
          await failUnlink(const UpstreamAccountNotFoundException('gone'));
        }

        expect(bloc.state.unlinking, isNull);
        expect(bloc.state.accounts!.upstreamAccounts, [_steam]);
        expect(bloc.state.outcome, AccountUnlinked(_bgg));
        expect(remote.fetches, hasLength(1));
      });
    }

    test('an unlink already done elsewhere counts as unlinked', () async {
      await load(accountsFixture(accounts: [_bgg]));
      await unlink();

      await failUnlink(const UpstreamAccountNotFoundException('gone'));

      expect(bloc.state.accounts!.upstreamAccounts, isEmpty);
      expect(bloc.state.outcome, AccountUnlinked(_bgg));
      expect(bloc.state.canLinkBoardGameGeek, isTrue);
    });

    test('that is forbidden leaves the list, with no second request', () async {
      final accounts = accountsFixture(accounts: [_bgg]);
      await load(accounts);
      await unlink();

      await failUnlink(const UpstreamAccountForbiddenException('no'));

      expect(bloc.state.unlinking, isNull);
      expect(bloc.state.accounts, accounts);
      expect(
        bloc.state.outcome,
        const AccountUnlinkFailed(unconfirmed: false),
      );
      expect(remote.fetches, hasLength(1));
    });

    for (final (label, error) in [
      ('transient', _transient),
      ('permanent', _permanent),
    ]) {
      test('a $label failure, with the account gone, is an unlink', () async {
        await load(accountsFixture(accounts: [_bgg]));
        await unlink();
        await failUnlink(error);
        final read = accountsFixture(accounts: [_steam]);

        await answerFetch(read);

        expect(bloc.state.unlinking, isNull);
        expect(bloc.state.accounts, read);
        expect(bloc.state.outcome, AccountUnlinked(_bgg));
        expect(remote.fetches, hasLength(2));
      });

      test('a $label failure, with the account there, failed', () async {
        await load(accountsFixture(accounts: [_bgg]));
        await unlink();
        await failUnlink(error);

        await answerFetch(accountsFixture(accounts: [_bgg]));

        expect(bloc.state.unlinking, isNull);
        expect(bloc.state.accounts!.upstreamAccounts, [_bgg]);
        expect(
          bloc.state.outcome,
          const AccountUnlinkFailed(unconfirmed: false),
        );
        expect(remote.fetches, hasLength(2));
      });

      test('a $label failure, with a failed re-read, is unconfirmed', () async {
        final accounts = accountsFixture(accounts: [_bgg]);
        await load(accounts);
        await unlink();
        await failUnlink(error);

        await failFetch();

        expect(bloc.state.unlinking, isNull);
        expect(bloc.state.status, LinkedAccountsStatus.loaded);
        expect(bloc.state.accounts, accounts);
        expect(
          bloc.state.outcome,
          const AccountUnlinkFailed(unconfirmed: true),
        );
        expect(remote.fetches, hasLength(2));
      });
    }
  });

  group('one request at a time', () {
    test('a read asked for while a write is out sends nothing', () async {
      await load(accountsFixture());
      await add(const BoardGameGeekLinkRequested('bgfan'));

      await add(const LinkedAccountsRequested());

      expect(remote.fetches, hasLength(1));
      expect(bloc.state.status, LinkedAccountsStatus.loaded);
      remote.links.single.answer.complete(_bgg);
      await settle();
    });

    test('nor while an unlink is out', () async {
      await load(accountsFixture(accounts: [_bgg]));
      await add(LinkedAccountUnlinkRequested(_bgg));

      await add(const LinkedAccountsRequested());

      expect(remote.fetches, hasLength(1));
      remote.unlinks.single.answer.complete();
      await settle();
    });

    test('a write before the list has loaded sends nothing', () async {
      await add(const BoardGameGeekLinkRequested('bgfan'));
      await add(const LinkedAccountsRequested());
      await add(const BoardGameGeekLinkRequested('bgfan'));
      await add(LinkedAccountUnlinkRequested(_bgg));
      await failFetch();
      await add(const BoardGameGeekLinkRequested('bgfan'));
      await add(LinkedAccountUnlinkRequested(_bgg));

      expect(remote.links, isEmpty);
      expect(remote.unlinks, isEmpty);
    });

    test('a second write while one is out is dropped', () async {
      await load(accountsFixture());
      await add(const BoardGameGeekLinkRequested('bgfan'));

      await add(const BoardGameGeekLinkRequested('other'));

      expect(remote.links, hasLength(1));
      remote.links.single.answer.complete(_bgg);
      await settle();
      expect(remote.links, hasLength(1));
    });

    test('a link and an unlink cannot both go out', () async {
      await load(accountsFixture(accounts: [_steam]));
      await add(const BoardGameGeekLinkRequested('bgfan'));

      await add(LinkedAccountUnlinkRequested(_steam));

      expect(remote.unlinks, isEmpty);
      remote.links.single.answer.complete(_bgg);
      await settle();
      expect(remote.unlinks, isEmpty);
    });
  });

  test('LinkedAccountsOutcomeCleared retires the outcome', () async {
    await load(accountsFixture(accounts: [_bgg]));
    await add(LinkedAccountUnlinkRequested(_bgg));
    remote.unlinks.single.answer.complete();
    await settle();

    await add(const LinkedAccountsOutcomeCleared());

    expect(bloc.state.outcome, isNull);
  });

  group('closing while', () {
    /// Closes the bloc with a request out, answers it, and expects no state
    /// and no error to follow.
    Future<void> closeThen(void Function() answer) async {
      final states = <LinkedAccountsState>[];
      final errors = <Object>[];
      final sub = bloc.stream.listen(states.add, onError: errors.add);
      // Close first: it cancels the handler's emitter, which is what a screen
      // that left does.
      await bloc.close();
      answer();
      await settle();
      await sub.cancel();

      expect(states, isEmpty);
      expect(errors, isEmpty);
    }

    test('a link is out emits nothing and throws nothing', () async {
      await load(accountsFixture());
      await add(const BoardGameGeekLinkRequested('bgfan'));

      await closeThen(() => remote.links.single.answer.complete(_bgg));
    });

    test('a link is about to be refused emits nothing and sends '
        'nothing', () async {
      await load(accountsFixture());
      await add(const BoardGameGeekLinkRequested('bgfan'));

      await closeThen(
        () => remote.links.single.answer.completeError(_transient),
      );

      expect(remote.fetches, hasLength(1));
    });

    test(
      'an unlink is about to fail emits nothing and sends nothing',
      () async {
        await load(accountsFixture(accounts: [_bgg]));
        await add(LinkedAccountUnlinkRequested(_bgg));

        await closeThen(
          () => remote.unlinks.single.answer.completeError(_transient),
        );

        expect(remote.fetches, hasLength(1));
      },
    );

    test("a link's re-read is out emits nothing and throws nothing", () async {
      await load(accountsFixture());
      await add(const BoardGameGeekLinkRequested('bgfan'));
      await failLink(_transient);

      await closeThen(
        () => remote.fetches.last.answer.complete(accountsFixture()),
      );
    });

    test("an unlink's re-read is out emits nothing and throws "
        'nothing', () async {
      await load(accountsFixture(accounts: [_bgg]));
      await add(LinkedAccountUnlinkRequested(_bgg));
      await failUnlink(_transient);

      await closeThen(
        () => remote.fetches.last.answer.completeError(_transient),
      );
    });

    test('a read is out emits nothing and throws nothing', () async {
      await add(const LinkedAccountsRequested());

      await closeThen(
        () => remote.fetches.single.answer.complete(accountsFixture()),
      );
    });
  });

  group('an Error', () {
    /// Runs [body] with a bloc of its own, and answers what escaped it.
    Future<List<Object>> escaping(
      Future<void> Function(LinkedAccountsBloc bloc) body,
    ) async {
      final errors = <Object>[];
      await runZonedGuarded(
        () async {
          final guarded = LinkedAccountsBloc(
            remote: remote,
            acceptLanguage: () => null,
          )..add(const LinkedAccountsRequested());
          await settle();
          await answerFetch(accountsFixture(accounts: [_bgg]));
          await body(guarded);
          await guarded.close();
        },
        (error, _) => errors.add(error),
      );
      return errors;
    }

    test('from a link clears the busy flag, then propagates', () async {
      final errors = await escaping((guarded) async {
        guarded.add(const BoardGameGeekLinkRequested('bgfan'));
        await settle();

        remote.links.single.answer.completeError(StateError('bug'));
        await settle();

        expect(guarded.state.linking, isFalse);
      });

      expect(errors, contains(isA<StateError>()));
    });

    test('from an unlink clears the busy flag, then propagates', () async {
      final errors = await escaping((guarded) async {
        guarded.add(LinkedAccountUnlinkRequested(_bgg));
        await settle();

        remote.unlinks.single.answer.completeError(StateError('bug'));
        await settle();

        expect(guarded.state.unlinking, isNull);
      });

      expect(errors, contains(isA<StateError>()));
    });
  });

  test("the link event's toString leaves the username out", () {
    const event = BoardGameGeekLinkRequested('SecretFan');

    expect('$event', isNot(contains('SecretFan')));
    expect('$event', contains('BoardGameGeekLinkRequested'));
  });
}
