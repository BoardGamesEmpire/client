import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/src/people/user_profile_state.dart';

/// Reads another person's profile, once when the page opens and again on a
/// retry (#540).
///
/// Nothing is stored: the profile is held for the page and read again when
/// the page is opened again, so the server's answer for this viewer is always
/// what shows. A 404 is [UserProfileHidden], an answer; a 403 is a failure
/// that says it was refused; any other failure is a failure.
class UserProfileCubit extends Cubit<UserProfileState> {
  UserProfileCubit({required this._remote, required this._userId})
    : super(const UserProfileLoading());

  final UserProfileRemoteDataSource _remote;
  final String _userId;

  /// Counts the reads, so an answer to an older one changes nothing.
  int _reads = 0;

  Future<void> load() async {
    if (isClosed) return;
    final read = ++_reads;
    emit(const UserProfileLoading());

    final UserProfileState answer;
    try {
      answer = UserProfileShown(await _remote.fetchById(_userId));
    } on UserProfileNotFoundException {
      return _answered(read, const UserProfileHidden());
    } on UserProfileRefusedException {
      return _answered(read, const UserProfileFailed(refused: true));
    } on Object catch (error, stackTrace) {
      // A caller's bug, an id that is no path segment, is not the server's
      // answer: report it, and still say the read failed.
      if (error is ArgumentError) addError(error, stackTrace);
      return _answered(read, const UserProfileFailed(refused: false));
    }
    _answered(read, answer);
  }

  void _answered(int read, UserProfileState answer) {
    if (isClosed || read != _reads) return;
    emit(answer);
  }
}
