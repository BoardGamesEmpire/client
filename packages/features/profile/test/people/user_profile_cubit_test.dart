import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/src/people/user_profile_cubit.dart';
import 'package:profile/src/people/user_profile_state.dart';

import '../support/fake_user_profile_remote.dart';

/// Pins how another person's profile is read (#540): what the server's
/// answers mean, and that a failure is told apart from "nothing to read".
void main() {
  late FakeUserProfileRemote remote;
  late UserProfileCubit cubit;

  setUp(() {
    remote = FakeUserProfileRemote();
    cubit = UserProfileCubit(remote: remote, userId: 'user-2');
  });

  tearDown(() => cubit.close());

  test('load shows the profile', () async {
    expect(cubit.state, isA<UserProfileLoading>());

    final loading = cubit.load();
    remote.fetchesById.single.complete(otherProfileFixture());
    await loading;

    expect(remote.fetchedIds, ['user-2']);
    final state = cubit.state;
    expect(state, isA<UserProfileShown>());
    expect((state as UserProfileShown).profile.username, 'grace');
  });

  test('404 is hidden', () async {
    final loading = cubit.load();
    remote.fetchesById.single.completeError(
      const UserProfileNotFoundException('none', statusCode: 404),
    );
    await loading;

    expect(cubit.state, isA<UserProfileHidden>());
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
    remote.fetchesById.last.complete(otherProfileFixture());
    await second;

    expect(remote.fetchedIds, ['user-2', 'user-2']);
    expect(cubit.state, isA<UserProfileShown>());
  });

  test('an answer to an older read is dropped', () async {
    final first = cubit.load();
    final second = cubit.load();
    remote.fetchesById.last.complete(otherProfileFixture(username: 'new'));
    await second;
    remote.fetchesById.first.complete(otherProfileFixture(username: 'old'));
    await first;

    expect((cubit.state as UserProfileShown).profile.username, 'new');
  });
}
