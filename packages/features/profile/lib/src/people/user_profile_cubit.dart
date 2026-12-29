import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/src/people/user_profile_state.dart';

/// Reads a person's profile through the read it is given: another person's
/// (#540), or the user's own (#1477).
///
/// Nothing is stored: the profile is held for the page and read again when
/// the page is opened again, so the server's answer for this viewer is always
/// what shows. A closed profile is [UserProfileClosed] and a 404 is
/// [UserProfileUnavailable], both answers; a 403 is a failure that says it was
/// refused; any other failure is a failure.
class UserProfileCubit extends Cubit<UserProfileState> {
  UserProfileCubit({required this._read}) : super(const UserProfileLoading());

  final Future<ViewedProfile> Function() _read;

  /// Counts the reads, so an answer to an older one changes nothing.
  int _reads = 0;

  /// Whether [readAgainIfClosed] was asked for while the current read was
  /// still out, and so may have missed what it was asked for.
  bool _readAgainAsked = false;

  /// Reads the profile in place of whatever shows, as the page opens and on
  /// a retry.
  Future<void> load() async {
    if (isClosed) return;
    final read = ++_reads;
    _readAgainAsked = false;
    emit(const UserProfileLoading());
    _answered(read, await _answer());
  }

  /// Reads a closed profile again, as when the viewer and its owner have just
  /// become friends (#1507). The closed page stays while it reads, and if the
  /// read fails, as [refresh] has it.
  ///
  /// While the profile is loading, the answer on its way may have left the
  /// server before that, so a closed one is read once more.
  Future<void> readAgainIfClosed() async {
    if (isClosed) return;
    if (state is UserProfileLoading) {
      _readAgainAsked = true;
      return;
    }
    if (state is UserProfileClosed) await refresh();
  }

  /// Reads the profile again while the one on show, open or closed, stays. If
  /// the read fails, whatever the failure, it still stays, marked as out of
  /// date. With none on show it is a [load].
  ///
  /// [asked] is a read the user pressed a button for: the state says it is
  /// running, and a second press while it is starts nothing.
  Future<void> refresh({bool asked = false}) async {
    if (isClosed) return;
    final shown = state;
    if (shown is! UserProfileOnShow) return load();
    if (asked && shown.refreshing) return;

    final read = ++_reads;
    if (asked) {
      emit(shown.marked(outdated: shown.outdated, refreshing: true));
    }
    final answer = await _answer();
    _answered(
      read,
      answer is UserProfileOnShow ? answer : shown.marked(outdated: true),
    );
  }

  Future<UserProfileState> _answer() async {
    try {
      return switch (await _read()) {
        OpenProfile(:final profile) => UserProfileShown(profile),
        ClosedProfile(:final username) => UserProfileClosed(username),
      };
    } on UserProfileNotFoundException {
      return const UserProfileUnavailable();
    } on UserProfileRefusedException {
      return const UserProfileFailed(refused: true);
    } on Object catch (error, stackTrace) {
      // A caller's bug, an id that is no path segment, is not the server's
      // answer: report it, and still say the read failed.
      if (error is ArgumentError && !isClosed) addError(error, stackTrace);
      return const UserProfileFailed(refused: false);
    }
  }

  void _answered(int read, UserProfileState answer) {
    if (isClosed || read != _reads) return;
    final asked = _readAgainAsked;
    _readAgainAsked = false;
    emit(answer);
    if (asked && answer is UserProfileClosed) unawaited(readAgainIfClosed());
  }
}
