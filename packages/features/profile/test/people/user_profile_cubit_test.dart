import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/src/people/user_profile_cubit.dart';
import 'package:profile/src/people/user_profile_state.dart';

import '../support/fake_user_profile_remote.dart';

/// Pins how a profile is read (#540): what the server's answers mean, that a
/// failure is told apart from "nothing to read", and that a profile on show
/// stays while it is read again (#1477).
void main() {
  late FakeUserProfileRemote remote;
  late UserProfileCubit cubit;

  setUp(() {
    remote = FakeUserProfileRemote();
    cubit = UserProfileCubit(read: () => remote.fetchById('user-2'));
  });

  tearDown(() => cubit.close());

  test('load shows the profile', () async {
    expect(cubit.state, isA<UserProfileLoading>());

    final loading = cubit.load();
    remote.fetchesById.single.complete(OpenProfile(otherProfileFixture()));
    await loading;

    expect(remote.fetchedIds, ['user-2']);
    final state = cubit.state;
    expect(state, isA<UserProfileShown>());
    expect((state as UserProfileShown).profile.username, 'grace');
  });

  test('a closed profile is closed, with its username', () async {
    final loading = cubit.load();
    remote.fetchesById.single.complete(
      const ClosedProfile(userId: 'user-2', username: 'grace'),
    );
    await loading;

    expect(cubit.state, const UserProfileClosed('grace'));
  });

  test('404 is unavailable', () async {
    final loading = cubit.load();
    remote.fetchesById.single.completeError(
      const UserProfileNotFoundException('none', statusCode: 404),
    );
    await loading;

    expect(cubit.state, isA<UserProfileUnavailable>());
  });

  test('403 is failed and refused', () async {
    final loading = cubit.load();
    remote.fetchesById.single.completeError(
      const UserProfileRefusedException('no', statusCode: 403),
    );
    await loading;

    expect(cubit.state, const UserProfileFailed(refused: true));
  });

  test('transient failure is failed and not refused', () async {
    final loading = cubit.load();
    remote.fetchesById.single.completeError(
      const UserProfileTransientException('down', statusCode: 503),
    );
    await loading;

    expect(cubit.state, const UserProfileFailed(refused: false));
  });

  test('a permanent failure is failed and not refused', () async {
    final loading = cubit.load();
    remote.fetchesById.single.completeError(
      const UserProfilePermanentException('odd', statusCode: 400),
    );
    await loading;

    expect(cubit.state, const UserProfileFailed(refused: false));
  });

  test('retry after failure loads again', () async {
    final first = cubit.load();
    remote.fetchesById.first.completeError(
      const UserProfileTransientException('down'),
    );
    await first;
    expect(cubit.state, isA<UserProfileFailed>());

    final second = cubit.load();
    expect(cubit.state, isA<UserProfileLoading>());
    remote.fetchesById.last.complete(OpenProfile(otherProfileFixture()));
    await second;

    expect(remote.fetchedIds, ['user-2', 'user-2']);
    expect(cubit.state, isA<UserProfileShown>());
  });

  test('an answer to an older read is dropped', () async {
    final first = cubit.load();
    final second = cubit.load();
    remote.fetchesById.last.complete(
      OpenProfile(otherProfileFixture(username: 'new')),
    );
    await second;
    remote.fetchesById.first.complete(
      OpenProfile(otherProfileFixture(username: 'old')),
    );
    await first;

    expect((cubit.state as UserProfileShown).profile.username, 'new');
  });

  group('readAgainIfClosed (#1507)', () {
    const closed = ClosedProfile(userId: 'user-2', username: 'grace');

    Future<void> showClosed() async {
      final loading = cubit.load();
      remote.fetchesById.last.complete(closed);
      await loading;
    }

    test('keeps the closed page while it reads, then opens it', () async {
      await showClosed();
      final states = <UserProfileState>[];
      final states$ = cubit.stream.listen(states.add);

      final reading = cubit.readAgainIfClosed();
      expect(cubit.state, const UserProfileClosed('grace'));
      remote.fetchesById.last.complete(OpenProfile(otherProfileFixture()));
      await reading;
      await pumpEventQueue();

      expect(remote.fetchedIds, hasLength(2));
      expect(states, [UserProfileShown(otherProfileFixture())]);
      await states$.cancel();
    });

    for (final (name, error) in [
      ('transient', const UserProfileTransientException('down')),
      ('refused', const UserProfileRefusedException('no', statusCode: 403)),
      ('not found', const UserProfileNotFoundException('none')),
    ]) {
      test('a $name failure keeps the closed page, out of date', () async {
        await showClosed();

        final reading = cubit.readAgainIfClosed();
        remote.fetchesById.last.completeError(error);
        await reading;

        expect(
          cubit.state,
          const UserProfileClosed('grace', outdated: true),
        );
      });
    }

    test('one that failed is tried again on request, once at a time', () async {
      await showClosed();
      final reading = cubit.readAgainIfClosed();
      remote.fetchesById.last.completeError(
        const UserProfileTransientException('down'),
      );
      await reading;

      final asked = cubit.refresh(asked: true);
      expect(
        cubit.state,
        const UserProfileClosed('grace', outdated: true, refreshing: true),
      );
      await cubit.refresh(asked: true);
      expect(remote.fetchedIds, hasLength(3));

      remote.fetchesById.last.complete(closed);
      await asked;
      expect(cubit.state, const UserProfileClosed('grace'));
    });

    test('does nothing on a profile that is open', () async {
      final loading = cubit.load();
      remote.fetchesById.last.complete(OpenProfile(otherProfileFixture()));
      await loading;

      await cubit.readAgainIfClosed();

      expect(remote.fetchedIds, hasLength(1));
    });

    test('asked for while the first read is out, a closed answer is read '
        'once more', () async {
      final loading = cubit.load();
      await cubit.readAgainIfClosed();
      expect(remote.fetchedIds, hasLength(1));

      remote.fetchesById.last.complete(closed);
      await loading;
      await pumpEventQueue();
      expect(remote.fetchedIds, hasLength(2));

      remote.fetchesById.last.complete(closed);
      await pumpEventQueue();
      expect(remote.fetchedIds, hasLength(2));
      expect(cubit.state, const UserProfileClosed('grace'));
    });

    test('a read started after it was asked for is not read twice', () async {
      final first = cubit.load();
      await cubit.readAgainIfClosed();

      // It takes the first one's place before that one answers.
      final second = cubit.load();
      remote.fetchesById.last.complete(closed);
      await second;
      await pumpEventQueue();

      expect(remote.fetchedIds, hasLength(2));
      remote.fetchesById.first.complete(closed);
      await first;
    });

    // The retry began after the friendship, so its answer already counts it.
    test('asked for during a read that fails, a retry that answers closed is '
        'not read twice', () async {
      final loading = cubit.load();
      await cubit.readAgainIfClosed();
      remote.fetchesById.last.completeError(
        const UserProfileTransientException('down'),
      );
      await loading;

      await showClosed();
      await pumpEventQueue();

      expect(remote.fetchedIds, hasLength(2));
    });
  });

  group('refresh (#1477)', () {
    Future<void> show({String username = 'grace'}) async {
      final loading = cubit.load();
      remote.fetchesById.last.complete(
        OpenProfile(otherProfileFixture(username: username)),
      );
      await loading;
    }

    UserProfileShown shown() => cubit.state as UserProfileShown;

    test('keeps the profile while it reads, and shows the new one', () async {
      await show();
      final states = <UserProfileState>[];
      final states$ = cubit.stream.listen(states.add);

      final refreshing = cubit.refresh();
      expect(shown().profile.username, 'grace');
      expect(shown().refreshing, isFalse);
      remote.fetchesById.last.complete(
        OpenProfile(otherProfileFixture(username: 'new')),
      );
      await refreshing;
      await pumpEventQueue();

      expect(remote.fetchedIds, hasLength(2));
      expect(states, [UserProfileShown(otherProfileFixture(username: 'new'))]);
      await states$.cancel();
    });

    for (final (name, error) in [
      ('transient', const UserProfileTransientException('down')),
      ('refused', const UserProfileRefusedException('no', statusCode: 403)),
      // Not even an answer that there is none takes away what is on show.
      ('not found', const UserProfileNotFoundException('none')),
    ]) {
      test('a $name failure keeps the profile, out of date', () async {
        await show();

        final refreshing = cubit.refresh();
        remote.fetchesById.last.completeError(error);
        await refreshing;

        expect(
          cubit.state,
          UserProfileShown(otherProfileFixture(), outdated: true),
        );
      });
    }

    test('one that was asked for says it is running, and runs once', () async {
      await show();
      final first = cubit.refresh();
      remote.fetchesById.last.completeError(
        const UserProfileTransientException('down'),
      );
      await first;

      final asked = cubit.refresh(asked: true);
      expect(
        cubit.state,
        UserProfileShown(
          otherProfileFixture(),
          outdated: true,
          refreshing: true,
        ),
      );
      await cubit.refresh(asked: true);
      expect(remote.fetchedIds, hasLength(3));

      remote.fetchesById.last.complete(OpenProfile(otherProfileFixture()));
      await asked;
      expect(cubit.state, UserProfileShown(otherProfileFixture()));
    });

    test('an answer to an earlier one is dropped', () async {
      await show();
      final first = cubit.refresh();
      final second = cubit.refresh();
      remote.fetchesById[2].complete(
        OpenProfile(otherProfileFixture(username: 'new')),
      );
      await second;
      remote.fetchesById[1].complete(
        OpenProfile(otherProfileFixture(username: 'old')),
      );
      await first;

      expect(
        cubit.state,
        UserProfileShown(otherProfileFixture(username: 'new')),
      );
    });

    test("an earlier one's failure is dropped too", () async {
      await show();
      final first = cubit.refresh();
      final second = cubit.refresh();
      remote.fetchesById[2].complete(
        OpenProfile(otherProfileFixture(username: 'new')),
      );
      await second;
      remote.fetchesById[1].completeError(
        const UserProfileTransientException('down'),
      );
      await first;

      expect(
        cubit.state,
        UserProfileShown(otherProfileFixture(username: 'new')),
      );
    });

    for (final (name, error) in [
      ('failed', const UserProfileTransientException('down')),
      ('unavailable', const UserProfileNotFoundException('none')),
    ]) {
      test('from $name it loads afresh', () async {
        final loading = cubit.load();
        remote.fetchesById.last.completeError(error);
        await loading;

        final refreshing = cubit.refresh();
        expect(cubit.state, const UserProfileLoading());
        remote.fetchesById.last.complete(OpenProfile(otherProfileFixture()));
        await refreshing;

        expect(cubit.state, UserProfileShown(otherProfileFixture()));
      });
    }
  });
}
