import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_settings/privacy_settings.dart';

import 'support/fake_user_settings_remote.dart';

const _typingOff = UserSettingsPatch(shareTyping: false);
const _collectionOff = UserSettingsPatch(showCollectionToFriends: false);

const _unreachable = UserSettingsTransientException('down');

/// A failed save as the state holds it. One nothing answered is in doubt.
PrivacySaveFailure _failed(
  UserSettingsPatch patch, {
  UserSettingsRemoteException cause = _unreachable,
  bool inDoubt = true,
}) => PrivacySaveFailure(cause: cause, patch: patch, inDoubt: inDoubt);

/// Counts who listens to its states.
class _ListenedCubit extends PrivacySettingsCubit {
  _ListenedCubit({required super.remote, required super.sessionIsLive});

  int listening = 0;

  @override
  Stream<PrivacySettingsState> get stream {
    final states = super.stream;
    return Stream.multi((listener) {
      listening++;
      final changes = states.listen(listener.add, onDone: listener.close);
      listener.onCancel = () {
        listening--;
        return changes.cancel();
      };
    });
  }
}

void main() {
  late FakeUserSettingsRemote remote;
  late bool live;
  late List<PrivacySettingsState> emitted;

  setUp(() {
    remote = FakeUserSettingsRemote();
    live = true;
    emitted = [];
  });

  PrivacySettingsCubit build({Future<bool> Function()? confirmSession}) {
    final cubit = PrivacySettingsCubit(
      remote: remote,
      sessionIsLive: () => live,
      confirmSession: confirmSession,
    );
    final states = cubit.stream.listen(emitted.add);
    addTearDown(states.cancel);
    addTearDown(cubit.close);
    return cubit;
  }

  /// A cubit that has read [settings].
  Future<PrivacySettingsCubit> read([UserSettings? settings]) async {
    final cubit = build();
    final reading = cubit.read();
    await pumpEventQueue();
    remote.reads.last.answer.complete(settings ?? settingsFixture());
    await reading;
    await pumpEventQueue();
    return cubit;
  }

  Future<void> answerRead(UserSettings settings) async {
    remote.reads.last.answer.complete(settings);
    await pumpEventQueue();
  }

  Future<void> answerWrite(int index, UserSettings settings) async {
    remote.writes[index].answer.complete(settings);
    await pumpEventQueue();
  }

  Future<void> failWrite(
    int index, [
    UserSettingsRemoteException failure = _unreachable,
  ]) async {
    remote.writes[index].answer.completeError(failure);
    await pumpEventQueue();
  }

  group('reading', () {
    test('holds what the server answers, and says while it reads', () async {
      final cubit = build();
      final reading = cubit.read();
      await pumpEventQueue();

      expect(cubit.state.reading, isTrue);
      expect(cubit.state.settings, isNull);

      await answerRead(settingsFixture(shareTyping: false));
      await reading;

      expect(cubit.state.reading, isFalse);
      expect(cubit.state.settings, settingsFixture(shareTyping: false));
    });

    test('a failure is kept, until the next read begins', () async {
      final cubit = build();
      final reading = cubit.read();
      await pumpEventQueue();
      remote.reads.single.answer.completeError(_unreachable);
      await reading;

      expect(cubit.state.readFailure, _unreachable);
      expect(cubit.state.reading, isFalse);

      final again = cubit.read();
      await pumpEventQueue();
      expect(cubit.state.readFailure, isNull);
      await answerRead(settingsFixture());
      await again;
    });

    test('a later read keeps what was read while it is out, and where it '
        'fails', () async {
      final cubit = await read(settingsFixture(shareTyping: false));

      final again = cubit.read();
      await pumpEventQueue();
      expect(cubit.state.settings, settingsFixture(shareTyping: false));
      remote.reads.last.answer.completeError(_unreachable);
      await again;

      expect(cubit.state.settings, settingsFixture(shareTyping: false));
    });

    test('a read asked for while one is out is that one', () async {
      final cubit = build();
      final first = cubit.read();
      final second = cubit.read();
      await pumpEventQueue();

      expect(remote.reads, hasLength(1));
      await answerRead(settingsFixture());
      await Future.wait([first, second]);
    });

    test('ensureRead twice reads once', () async {
      final cubit = build();
      final first = cubit.ensureRead();
      final second = cubit.ensureRead();
      await pumpEventQueue();
      await answerRead(settingsFixture());
      await Future.wait([first, second]);
      await cubit.ensureRead();

      expect(remote.reads, hasLength(1));
    });

    test('ensureRead reads again after a failure', () async {
      final cubit = build();
      final first = cubit.ensureRead();
      await pumpEventQueue();
      remote.reads.single.answer.completeError(_unreachable);
      await first;

      final second = cubit.ensureRead();
      await pumpEventQueue();

      expect(remote.reads, hasLength(2));
      await answerRead(settingsFixture());
      await second;
    });

    test('ensureRead never fails, whatever the remote throws', () async {
      final cubit = build();
      final reading = cubit.ensureRead();
      await pumpEventQueue();
      remote.reads.single.answer.completeError(StateError('unexpected'));

      await expectLater(reading, completes);
      expect(cubit.state.readFailure, isA<UserSettingsTransientException>());
      expect(cubit.state.reading, isFalse);
    });
  });

  group('changing a setting', () {
    test('shows the new value at once, and sends the patch', () async {
      final cubit = await read();

      final saving = cubit.change(_typingOff);
      await pumpEventQueue();

      expect(cubit.state.shown!.shareTyping, isFalse);
      expect(cubit.state.settings!.shareTyping, isTrue);
      expect(cubit.state.saving, {PrivacySetting.shareTyping: _typingOff});
      expect(remote.writes.single.argument, _typingOff);

      await answerWrite(0, settingsFixture(shareTyping: false));
      await saving;

      expect(cubit.state.saving, isEmpty);
      expect(cubit.state.settings!.shareTyping, isFalse);
      expect(cubit.state.failures, isEmpty);
    });

    test('each patch is filed under its own setting', () async {
      final cubit = await read();
      final patches = {
        PrivacySetting.shareTyping: _typingOff,
        PrivacySetting.showCollectionToFriends: _collectionOff,
        PrivacySetting.allowFriendRequests: const UserSettingsPatch(
          allowFriendRequests: false,
        ),
        PrivacySetting.householdInvites: const UserSettingsPatch(
          allowHouseholdInvitesFrom: Reach.friends,
        ),
        PrivacySetting.eventInvites: const UserSettingsPatch(
          allowEventInvitesFrom: Reach.private,
        ),
      };
      for (final patch in patches.values) {
        unawaited(cubit.change(patch));
      }
      await pumpEventQueue();

      expect(cubit.state.saving, patches);
      expect(
        cubit.state.shown,
        settingsFixture(
          shareTyping: false,
          showCollectionToFriends: false,
          allowFriendRequests: false,
          allowHouseholdInvitesFrom: Reach.friends,
          allowEventInvitesFrom: Reach.private,
        ),
      );

      final stored = cubit.state.shown!;
      for (var i = 0; i < patches.length; i++) {
        await answerWrite(i, stored);
      }
      expect(cubit.state.settings, stored);
      expect(cubit.state.saving, isEmpty);
    });

    test("the answer changes its own setting and the server's limits, and "
        'no other setting', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();

      await answerWrite(
        0,
        settingsFixture(
          shareTyping: false,
          allowFriendRequests: false,
          householdInviteLimit: Reach.friends,
        ),
      );

      expect(
        cubit.state.settings,
        settingsFixture(
          shareTyping: false,
          householdInviteLimit: Reach.friends,
        ),
      );
    });

    test('a failure puts the old value back, until the next change', () async {
      final cubit = await read();
      final saving = cubit.change(_typingOff);
      await pumpEventQueue();

      await failWrite(0);
      await saving;

      expect(cubit.state.shown!.shareTyping, isTrue);
      expect(cubit.state.saving, isEmpty);
      expect(cubit.state.failures, {
        PrivacySetting.shareTyping: _failed(_typingOff),
      });

      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      expect(cubit.state.failures, isEmpty);
      await answerWrite(1, settingsFixture(shareTyping: false));
    });

    test('the last page to close takes the failures and leaves the '
        'values', () async {
      final cubit = await read();
      cubit
        ..pageOpened()
        ..pageOpened();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await failWrite(0);

      cubit.pageClosed();
      expect(cubit.state.failures, contains(PrivacySetting.shareTyping));

      cubit.pageClosed();
      expect(cubit.state.failures, isEmpty);
      expect(cubit.state.settings, settingsFixture());
    });

    test('two settings saved at once each keep their own outcome', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      unawaited(cubit.change(_collectionOff));
      await pumpEventQueue();

      await failWrite(0);
      await answerWrite(1, settingsFixture(showCollectionToFriends: false));

      expect(
        cubit.state.settings,
        settingsFixture(showCollectionToFriends: false),
      );
      expect(cubit.state.failures.keys, [PrivacySetting.shareTyping]);
      expect(cubit.state.saving, isEmpty);
    });

    test('two saves answered in the other order each keep their '
        'value', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      unawaited(cubit.change(_collectionOff));
      await pumpEventQueue();

      // The second answers first, as the server stored it after both.
      await answerWrite(
        1,
        settingsFixture(shareTyping: false, showCollectionToFriends: false),
      );
      // The first's answer, read before the second was written.
      await answerWrite(0, settingsFixture(shareTyping: false));

      expect(
        cubit.state.settings,
        settingsFixture(shareTyping: false, showCollectionToFriends: false),
      );
    });

    test("an older answer doesn't undo a newer one's limits", () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      unawaited(cubit.change(_collectionOff));
      await pumpEventQueue();

      await answerWrite(
        1,
        settingsFixture(
          showCollectionToFriends: false,
          eventInviteLimit: Reach.friends,
        ),
      );
      await answerWrite(0, settingsFixture(shareTyping: false));

      expect(cubit.state.settings!.eventInviteLimit, Reach.friends);
    });

    test('nothing is sent before the settings are read', () async {
      final cubit = build();

      await cubit.change(_typingOff);

      expect(remote.writes, isEmpty);
    });
  });

  group('changing a setting that is still saving', () {
    const setting = PrivacySetting.eventInvites;
    const toFriendsOfFriends = UserSettingsPatch(
      allowEventInvitesFrom: Reach.friendsOfFriends,
    );
    const toFriends = UserSettingsPatch(allowEventInvitesFrom: Reach.friends);
    const toEveryone = UserSettingsPatch(allowEventInvitesFrom: Reach.public);
    const typingOn = UserSettingsPatch(shareTyping: true);
    const refused = UserSettingsPermanentException('no', statusCode: 400);

    UserSettings events(Reach reach) =>
        settingsFixture(allowEventInvitesFrom: reach);

    /// A cubit with [first] on its way, then [next] wished for.
    Future<PrivacySettingsCubit> wished(
      UserSettingsPatch first,
      List<UserSettingsPatch> next, {
      UserSettings? settings,
    }) async {
      final cubit = await read(settings);
      unawaited(cubit.change(first));
      await pumpEventQueue();
      for (final patch in next) {
        unawaited(cubit.change(patch));
      }
      await pumpEventQueue();
      return cubit;
    }

    test('shows the wish at once, and sends it once the first is '
        'answered', () async {
      final cubit = await wished(toFriendsOfFriends, [toFriends]);

      expect(remote.writes, hasLength(1));
      expect(cubit.state.shown!.allowEventInvitesFrom, Reach.friends);

      await answerWrite(0, events(Reach.friendsOfFriends));

      expect(remote.writes, hasLength(2));
      expect(remote.writes.last.argument, toFriends);
      expect(cubit.state.settings, events(Reach.friendsOfFriends));
      expect(cubit.state.shown!.allowEventInvitesFrom, Reach.friends);
      expect(cubit.state.saving.keys, [setting]);

      await answerWrite(1, events(Reach.friends));

      expect(remote.writes, hasLength(2));
      expect(cubit.state.settings, events(Reach.friends));
      expect(cubit.state.saving, isEmpty);
    });

    test('a wish back at what is on its way sends nothing more', () async {
      final cubit = await wished(typingOn, [
        _typingOff,
        typingOn,
      ], settings: settingsFixture(shareTyping: false));

      await answerWrite(0, settingsFixture());

      expect(remote.writes, hasLength(1));
      expect(cubit.state.shown!.shareTyping, isTrue);
      expect(cubit.state.saving, isEmpty);
    });

    test('off, then on again, while the first is out, sends on after '
        'it', () async {
      final cubit = await wished(_typingOff, [typingOn]);
      expect(cubit.state.shown!.shareTyping, isTrue);

      await answerWrite(0, settingsFixture(shareTyping: false));
      expect(remote.writes.last.argument, typingOn);
      await answerWrite(1, settingsFixture());

      expect(cubit.state.settings!.shareTyping, isTrue);
      expect(cubit.state.saving, isEmpty);
    });

    test('a first that fails after the wish changed goes round with the new '
        'one, and says nothing', () async {
      final cubit = await wished(toFriendsOfFriends, [toFriends]);

      await failWrite(0, refused);

      expect(remote.writes.last.argument, toFriends);
      expect(cubit.state.failures, isEmpty);
      expect(cubit.state.shown!.allowEventInvitesFrom, Reach.friends);

      await answerWrite(1, events(Reach.friends));
      expect(cubit.state.settings, events(Reach.friends));
      expect(cubit.state.saving, isEmpty);
    });

    test('a first refused, with the wish back at what is stored, sends '
        'nothing and says nothing', () async {
      final cubit = await wished(toFriendsOfFriends, [toEveryone]);

      await failWrite(0, refused);

      expect(remote.writes, hasLength(1));
      expect(cubit.state.failures, isEmpty);
      expect(cubit.state.saving, isEmpty);
      expect(cubit.state.shown, settingsFixture());
    });

    test('a first with no answer, with the wish back at what was stored, '
        'sends it, as the server may hold the other', () async {
      final cubit = await wished(_typingOff, [typingOn]);

      await failWrite(0);

      expect(remote.writes, hasLength(2));
      expect(remote.writes.last.argument, typingOn);
      await answerWrite(1, settingsFixture());
      expect(cubit.state.failures, isEmpty);
      expect(cubit.state.saving, isEmpty);
    });

    test('a doubt stays through a refusal of the next', () async {
      final cubit = await wished(toFriendsOfFriends, [toFriends]);
      await failWrite(0);
      unawaited(cubit.change(toEveryone));
      await pumpEventQueue();

      await failWrite(1, refused);

      expect(remote.writes.last.argument, toEveryone);
      expect(remote.writes, hasLength(3));
      await answerWrite(2, events(Reach.public));
      expect(cubit.state.saving, isEmpty);
    });

    test('an answer ends the doubt', () async {
      final cubit = await wished(toFriendsOfFriends, [toFriends]);
      await failWrite(0);
      unawaited(cubit.change(toEveryone));
      await answerWrite(1, events(Reach.friends));
      unawaited(cubit.change(toFriends));

      await failWrite(2, refused);

      expect(remote.writes, hasLength(3));
      expect(cubit.state.shown, events(Reach.friends));
      expect(cubit.state.failures, isEmpty);
      expect(cubit.state.saving, isEmpty);
    });

    test('a last that fails puts back what the server last answered, and '
        'speaks for itself', () async {
      final cubit = await wished(toFriendsOfFriends, [toFriends]);
      await answerWrite(0, events(Reach.friendsOfFriends));

      await failWrite(1, refused);

      expect(cubit.state.shown, events(Reach.friendsOfFriends));
      expect(cubit.state.failures, {
        setting: _failed(toFriends, cause: refused, inDoubt: false),
      });
      expect(cubit.state.saving, isEmpty);
    });

    const limited = UserSettingsTransientException('slow', statusCode: 429);

    test('a chain that ends refused, with the doubt standing, says the save '
        'may not have been made', () async {
      final cubit = await wished(toFriendsOfFriends, [toFriends]);
      await failWrite(0);

      await failWrite(1, limited);

      expect(cubit.state.failures, {
        setting: _failed(toFriends, cause: limited),
      });
      expect(cubit.state.saving, isEmpty);
    });

    // The doubt is about what the server holds, so it outlives the chain that
    // raised it.
    for (final (name, stored, lost, next, back) in [
      (
        'a looser value under a wish back at a stricter one',
        Reach.friends,
        toEveryone,
        toFriendsOfFriends,
        toFriends,
      ),
      (
        'a stricter value under a wish back at a looser one',
        Reach.public,
        toFriendsOfFriends,
        toFriends,
        toEveryone,
      ),
    ]) {
      test('a doubt about $name lasts into the next chain, which sends the '
          'wish', () async {
        final cubit = await wished(lost, const [], settings: events(stored));
        await failWrite(0);

        unawaited(cubit.change(next));
        await pumpEventQueue();
        unawaited(cubit.change(back));
        await failWrite(1, limited);

        expect(remote.writes, hasLength(3));
        expect(remote.writes.last.argument, back);
        await answerWrite(2, events(stored));
        expect(cubit.state.saving, isEmpty);
        expect(cubit.state.failures, isEmpty);
      });
    }

    test('a doubt from an earlier chain is in what a later refusal '
        'says', () async {
      final cubit = await wished(toFriendsOfFriends, const []);
      await failWrite(0);
      unawaited(cubit.change(toFriends));
      await pumpEventQueue();

      await failWrite(1, refused);

      expect(cubit.state.failures, {
        setting: _failed(toFriends, cause: refused),
      });
    });

    /// Picks Friends, goes back to Everyone while that is out, and has Friends
    /// refused, from [write] on: a doubt still standing sends Everyone.
    Future<void> goBack(PrivacySettingsCubit cubit, {int write = 1}) async {
      unawaited(cubit.change(toFriends));
      await pumpEventQueue();
      unawaited(cubit.change(toEveryone));
      await failWrite(write, refused);
    }

    test('an answered save ends the doubt for the chains after it', () async {
      final cubit = await wished(toFriendsOfFriends, const []);
      await failWrite(0);
      unawaited(cubit.change(toEveryone));
      await pumpEventQueue();
      await answerWrite(1, events(Reach.public));

      await goBack(cubit, write: 2);

      expect(remote.writes, hasLength(3));
      expect(cubit.state.saving, isEmpty);
    });

    test('a read begun after the doubt arose ends it', () async {
      final cubit = await wished(toFriendsOfFriends, const []);
      await failWrite(0);
      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(settingsFixture());
      await reading;

      await goBack(cubit);

      expect(remote.writes, hasLength(2));
      expect(cubit.state.saving, isEmpty);
    });

    test('a read begun before the doubt arose, or one that fails, leaves '
        'it', () async {
      final cubit = await read();
      final before = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(toFriendsOfFriends));
      await pumpEventQueue();
      await failWrite(0);
      await answerRead(settingsFixture());
      await before;
      final after = cubit.read();
      await pumpEventQueue();
      remote.reads.last.answer.completeError(_unreachable);
      await after;

      await goBack(cubit);

      expect(remote.writes, hasLength(3));
      expect(remote.writes.last.argument, toEveryone);
      await answerWrite(2, events(Reach.public));
    });
  });

  group('a read beside a save', () {
    /// The settings as they were before any save, with [showCollection]
    /// changed elsewhere, which a read is to bring in.
    UserSettings before() => settingsFixture(allowFriendRequests: false);

    test('one that began before the save and answers after it leaves the '
        'saved value, and brings the others', () async {
      final cubit = await read();
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await answerWrite(0, settingsFixture(shareTyping: false));

      await answerRead(before());
      await reading;

      expect(
        cubit.state.settings,
        settingsFixture(shareTyping: false, allowFriendRequests: false),
      );
    });

    const toFriends = UserSettingsPatch(allowEventInvitesFrom: Reach.friends);
    const refusal = UserSettingsPermanentException('no', statusCode: 400);

    /// A cubit holding Everyone, with a save of Friends and a read both out,
    /// the read begun [first] or during the save, and answered with No one:
    /// another device's choice, or what the server held before the save.
    Future<PrivacySettingsCubit> answeredBeside({required bool first}) async {
      final cubit = await read();
      final before = first ? cubit.read() : null;
      await pumpEventQueue();
      unawaited(cubit.change(toFriends));
      await pumpEventQueue();
      final reading = before ?? cubit.read();
      await pumpEventQueue();
      await answerRead(
        settingsFixture(
          allowFriendRequests: false,
          allowEventInvitesFrom: Reach.private,
        ),
      );
      await reading;
      return cubit;
    }

    for (final (name, first) in [
      ('before the save', true),
      ('during the save', false),
    ]) {
      test('one that began $name and answers while it is out is held under '
          'the wish, and an answered save overrides it', () async {
        final cubit = await answeredBeside(first: first);

        expect(cubit.state.settings!.allowEventInvitesFrom, Reach.private);
        expect(cubit.state.shown!.allowEventInvitesFrom, Reach.friends);
        expect(cubit.state.settings!.allowFriendRequests, isFalse);
        expect(cubit.state.saving, isNotEmpty);

        await answerWrite(
          0,
          settingsFixture(allowEventInvitesFrom: Reach.friends),
        );

        expect(cubit.state.settings!.allowEventInvitesFrom, Reach.friends);
        expect(cubit.state.shown!.allowEventInvitesFrom, Reach.friends);
        expect(cubit.state.failures, isEmpty);
      });

      test('one that began $name and answers while it is out is what is left '
          'where the save is refused', () async {
        final cubit = await answeredBeside(first: first);

        await failWrite(0, refusal);

        expect(cubit.state.shown!.allowEventInvitesFrom, Reach.private);
        expect(cubit.state.saving, isEmpty);
        expect(cubit.state.failures, {
          PrivacySetting.eventInvites: _failed(
            toFriends,
            cause: refusal,
            inDoubt: false,
          ),
        });
      });
    }

    /// A cubit with Friends on its way, and a read that shows Friends already.
    Future<PrivacySettingsCubit> shownBeside() async {
      final cubit = await read();
      unawaited(cubit.change(toFriends));
      await pumpEventQueue();
      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(
        settingsFixture(allowEventInvitesFrom: Reach.friends),
      );
      await reading;
      return cubit;
    }

    test('one that showed what was asked, before the save was refused, leaves '
        'nothing to say', () async {
      final cubit = await shownBeside();

      await failWrite(0, refusal);

      expect(cubit.state.shown!.allowEventInvitesFrom, Reach.friends);
      expect(cubit.state.failures, isEmpty);
      expect(cubit.state.saving, isEmpty);
    });

    test('one that showed what was asked, before the save got no answer, '
        'leaves the doubt said', () async {
      final cubit = await shownBeside();

      await failWrite(0);

      expect(cubit.state.failures, {
        PrivacySetting.eventInvites: _failed(toFriends),
      });
    });

    test('one that began during the save and answers after it leaves the '
        'saved value', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      final reading = cubit.read();
      await pumpEventQueue();
      await answerWrite(0, settingsFixture(shareTyping: false));

      await answerRead(before());
      await reading;

      expect(cubit.state.settings!.shareTyping, isFalse);
    });

    test('one that began after the save says what the setting is', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await answerWrite(0, settingsFixture(shareTyping: false));

      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(settingsFixture());
      await reading;

      expect(cubit.state.settings!.shareTyping, isTrue);
    });

    test('one that began before a chain of saves, answered after a failed '
        'last one, leaves what the first stored', () async {
      final cubit = await read();
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      unawaited(cubit.change(const UserSettingsPatch(shareTyping: true)));
      await answerWrite(0, settingsFixture(shareTyping: false));
      await failWrite(
        1,
        const UserSettingsPermanentException('no', statusCode: 400),
      );

      await answerRead(settingsFixture());
      await reading;

      expect(cubit.state.settings!.shareTyping, isFalse);
    });

    test('one that began before a save that failed says what the setting '
        'is', () async {
      final cubit = await read();
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await failWrite(0);

      // Changed elsewhere, or saved after all.
      await answerRead(settingsFixture(shareTyping: false));
      await reading;

      expect(cubit.state.settings!.shareTyping, isFalse);
    });

    test("one that answers with newer limits keeps them over an older save's "
        'answer', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(settingsFixture(eventInviteLimit: Reach.friends));
      await reading;

      await answerWrite(0, settingsFixture(shareTyping: false));

      expect(cubit.state.settings!.eventInviteLimit, Reach.friends);
    });

    test("one older than the limits held doesn't let an older save's answer "
        'undo them', () async {
      final cubit = await read();
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      unawaited(cubit.change(_collectionOff));
      await pumpEventQueue();
      await answerWrite(
        1,
        settingsFixture(
          showCollectionToFriends: false,
          eventInviteLimit: Reach.friends,
        ),
      );
      await answerRead(settingsFixture());
      await reading;

      await answerWrite(0, settingsFixture(shareTyping: false));

      expect(cubit.state.settings!.eventInviteLimit, Reach.friends);
    });

    for (final (name, failure, inDoubt)
        in <(String, UserSettingsRemoteException, bool)>[
          ('no answer', _unreachable, true),
          (
            'a server error',
            const UserSettingsTransientException('boom', statusCode: 500),
            true,
          ),
          (
            'a refusal',
            const UserSettingsPermanentException('no', statusCode: 403),
            false,
          ),
        ]) {
      /// A cubit whose save of typing off failed as [failure], and then read
      /// that typing is [typing].
      Future<PrivacySettingsCubit> readAfter({required bool typing}) async {
        final cubit = await read();
        unawaited(cubit.change(_typingOff));
        await pumpEventQueue();
        await failWrite(0, failure);
        expect(cubit.state.failures, {
          PrivacySetting.shareTyping: _failed(
            _typingOff,
            cause: failure,
            inDoubt: inDoubt,
          ),
        });

        final reading = cubit.read();
        await pumpEventQueue();
        await answerRead(settingsFixture(shareTyping: typing));
        await reading;
        return cubit;
      }

      test('one that began after a save with $name, and shows what was asked, '
          'drops its failure', () async {
        final cubit = await readAfter(typing: false);

        expect(cubit.state.failures, isEmpty);
      });

      test('one that began after a save with $name, and shows otherwise, says '
          'it was not made', () async {
        final cubit = await readAfter(typing: true);

        expect(cubit.state.failures, {
          PrivacySetting.shareTyping: _failed(
            _typingOff,
            cause: failure,
            inDoubt: false,
          ),
        });
      });
    }

    test('a save that never went out is told by the same rule', () async {
      var confirmed = true;
      final cubit = build(confirmSession: () async => confirmed);
      Future<void> readTyping({required bool typing}) async {
        final reading = cubit.read();
        await pumpEventQueue();
        await answerRead(settingsFixture(shareTyping: typing));
        await reading;
      }

      await readTyping(typing: true);
      confirmed = false;
      await cubit.change(_typingOff);
      confirmed = true;

      await readTyping(typing: true);
      expect(cubit.state.failures, {
        PrivacySetting.shareTyping: _failed(
          _typingOff,
          cause: privacySessionNotConfirmed,
          inDoubt: false,
        ),
      });
      await readTyping(typing: false);
      expect(cubit.state.failures, isEmpty);
    });

    test('one that began before the failure and shows otherwise, or one that '
        'fails, leaves it as it was', () async {
      final cubit = await read();
      final before = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await failWrite(0);
      await answerRead(settingsFixture());
      await before;
      expect(cubit.state.failures, {
        PrivacySetting.shareTyping: _failed(_typingOff),
      });

      final after = cubit.read();
      await pumpEventQueue();
      remote.reads.last.answer.completeError(_unreachable);
      await after;
      expect(cubit.state.failures, {
        PrivacySetting.shareTyping: _failed(_typingOff),
      });
    });

    test('one that began before the failure but shows what was asked drops '
        'it', () async {
      final cubit = await read();
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await failWrite(0);

      await answerRead(settingsFixture(shareTyping: false));
      await reading;

      expect(cubit.state.failures, isEmpty);
    });

    test('one that began before a second failure says nothing of it', () async {
      final cubit = await read();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await failWrite(0);
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await failWrite(1);

      await answerRead(settingsFixture());
      await reading;

      expect(cubit.state.failures, {
        PrivacySetting.shareTyping: _failed(_typingOff),
      });
    });

    test("one that began before a save doesn't undo its limits", () async {
      final cubit = await read();
      final reading = cubit.read();
      await pumpEventQueue();
      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await answerWrite(
        0,
        settingsFixture(
          shareTyping: false,
          householdInviteLimit: Reach.friends,
        ),
      );

      await answerRead(settingsFixture());
      await reading;

      expect(cubit.state.settings!.householdInviteLimit, Reach.friends);
    });
  });

  group('the session', () {
    test('once over, a late read says nothing', () async {
      final cubit = build();
      final reading = cubit.read();
      await pumpEventQueue();
      emitted.clear();

      live = false;
      await answerRead(settingsFixture());
      await reading;

      expect(emitted, isEmpty);
      expect(cubit.state.settings, isNull);
    });

    test("once over, a late save's answer says nothing", () async {
      final cubit = await read();
      final saving = cubit.change(_typingOff);
      final failing = cubit.change(_collectionOff);
      await pumpEventQueue();
      emitted.clear();

      live = false;
      await answerWrite(0, settingsFixture(shareTyping: false));
      await failWrite(1);
      await Future.wait([saving, failing]);

      expect(emitted, isEmpty);
    });

    test('once over, nothing is asked', () async {
      final cubit = await read();
      emitted.clear();
      live = false;

      await cubit.read();
      await cubit.change(_typingOff);
      cubit
        ..pageOpened()
        ..pageClosed();

      expect(remote.reads, hasLength(1));
      expect(remote.writes, isEmpty);
      expect(emitted, isEmpty);
    });

    test('closed with a read and a save out, their answers are '
        'dropped', () async {
      final cubit = await read();
      final reading = cubit.read();
      final saving = cubit.change(_typingOff);
      await pumpEventQueue();

      await cubit.close();
      await answerRead(settingsFixture());
      await answerWrite(0, settingsFixture(shareTyping: false));

      await expectLater(Future.wait([reading, saving]), completes);
      await expectLater(cubit.ensureRead(), completes);
      await expectLater(cubit.change(_collectionOff), completes);
      cubit
        ..pageOpened()
        ..pageClosed();
    });

    test('one that is no longer this user reads nothing', () async {
      final cubit = build(confirmSession: () async => false);

      await cubit.ensureRead();

      expect(remote.reads, isEmpty);
      expect(cubit.state.readFailure, isA<UserSettingsTransientException>());
    });

    test('one that is no longer this user sends nothing, and the value goes '
        'back', () async {
      var confirmed = true;
      final cubit = build(confirmSession: () async => confirmed);
      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(settingsFixture());
      await reading;

      confirmed = false;
      await cubit.change(_typingOff);

      expect(remote.writes, isEmpty);
      expect(cubit.state.shown!.shareTyping, isTrue);
      expect(cubit.state.failures, {
        PrivacySetting.shareTyping: _failed(
          _typingOff,
          cause: privacySessionNotConfirmed,
          inDoubt: false,
        ),
      });
    });

    test('one that ends while a read is being checked reads '
        'nothing', () async {
      final asked = Completer<bool>();
      final cubit = build(confirmSession: () => asked.future);
      final reading = cubit.read();
      await pumpEventQueue();

      live = false;
      asked.complete(true);
      await reading;

      expect(remote.reads, isEmpty);
    });

    test('one that ends while it is being checked sends nothing', () async {
      final asked = Completer<bool>();
      var checks = 0;
      final cubit = build(
        confirmSession: () => ++checks == 1 ? Future.value(true) : asked.future,
      );
      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(settingsFixture());
      await reading;

      final saving = cubit.change(_typingOff);
      await pumpEventQueue();
      live = false;
      asked.complete(true);
      await saving;

      expect(remote.writes, isEmpty);
    });
  });
  group('watching the settings', () {
    PrivacySettingsCubit unread() => PrivacySettingsCubit(
      remote: remote,
      sessionIsLive: () => live,
    );

    test('reads them where they are unread, then tells each change', () async {
      final cubit = unread();
      addTearDown(cubit.close);
      final heard = <bool>[];
      final listening = cubit.watch().listen(
        (settings) => heard.add(settings.shareTyping),
      );
      addTearDown(listening.cancel);
      await pumpEventQueue();
      expect(remote.reads, hasLength(1));
      expect(heard, isEmpty);

      await answerRead(settingsFixture());
      expect(heard.last, isTrue);

      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      // What the server holds, not the change still being saved.
      expect(heard.last, isTrue);
      await answerWrite(0, settingsFixture(shareTyping: false));
      expect(heard.last, isFalse);
    });

    test('tells what is held at once, without reading again', () async {
      final cubit = await read(settingsFixture(shareTyping: false));

      expect(await cubit.watch().first, isA<UserSettings>());
      expect(remote.reads, hasLength(1));
    });

    test('tells what a read brings while a save is out, and the save over it '
        'once answered', () async {
      final cubit = await read();
      final heard = <Reach>[];
      final listening = cubit.watch().listen(
        (settings) => heard.add(settings.allowEventInvitesFrom),
      );
      addTearDown(listening.cancel);
      unawaited(
        cubit.change(
          const UserSettingsPatch(allowEventInvitesFrom: Reach.friends),
        ),
      );
      final reading = cubit.read();
      await pumpEventQueue();
      await answerRead(settingsFixture(allowEventInvitesFrom: Reach.private));
      await reading;

      await answerWrite(
        0,
        settingsFixture(allowEventInvitesFrom: Reach.friends),
      );

      expect(heard, [Reach.public, Reach.private, Reach.friends]);
    });

    test('two listeners read once', () async {
      final cubit = unread();
      addTearDown(cubit.close);
      final first = cubit.watch().listen((_) {});
      final second = cubit.watch().listen((_) {});
      addTearDown(first.cancel);
      addTearDown(second.cancel);
      await pumpEventQueue();

      expect(remote.reads, hasLength(1));
    });

    test('a failed read tells nothing', () async {
      final cubit = unread();
      addTearDown(cubit.close);
      final heard = <UserSettings>[];
      final errors = <Object>[];
      final listening = cubit.watch().listen(heard.add, onError: errors.add);
      addTearDown(listening.cancel);
      await pumpEventQueue();

      remote.reads.single.answer.completeError(
        const UserSettingsTransientException('offline'),
      );
      await pumpEventQueue();

      expect(heard, isEmpty);
      expect(errors, isEmpty);
    });

    test('ends as the cubit closes, one already closed at once', () async {
      final cubit = unread();
      var ended = false;
      cubit.watch().listen((_) {}, onDone: () => ended = true);
      await pumpEventQueue();

      await cubit.close();
      await pumpEventQueue();

      expect(ended, isTrue);
      await expectLater(cubit.watch(), emitsDone);
    });

    test('stops hearing changes once cancelled', () async {
      final cubit = await read();
      final heard = <UserSettings>[];
      final listening = cubit.watch().listen(heard.add);
      await pumpEventQueue();
      await listening.cancel();

      unawaited(cubit.change(_typingOff));
      await pumpEventQueue();
      await answerWrite(0, settingsFixture(shareTyping: false));

      expect(heard, hasLength(1));
    });

    test('lets go of the cubit once cancelled', () async {
      final cubit = _ListenedCubit(remote: remote, sessionIsLive: () => live);
      addTearDown(cubit.close);
      final listening = cubit.watch().listen((_) {});
      await pumpEventQueue();
      expect(cubit.listening, 1);

      await listening.cancel();

      expect(cubit.listening, 0);
    });
  });
}
