import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_policy/src/privacy_policy_state.dart';

/// Reads the server's privacy policy, when the page opens, when the reader
/// picks another language, and on a retry (#593).
///
/// Nothing is stored: the policy is held for the page and read again each
/// time the page opens, so what shows is what the server serves now.
///
/// Every read asks with the app's current locale as `Accept-Language`, read
/// from `acceptLanguage` as the read starts, so a signed-out reader gets the
/// app's language. `lang` is sent only when the reader has picked a language:
/// it outranks a signed-in reader's stored language on the server, which
/// should otherwise win.
///
/// The last read wins. Each read is numbered, and an answer, or a failure,
/// whose number is not the newest changes nothing, so a language the reader
/// has already left cannot land over the one they chose.
class PrivacyPolicyCubit extends Cubit<PrivacyPolicyState> {
  PrivacyPolicyCubit({
    required this._remote,
    required this._endpoint,
    required this._acceptLanguage,
  }) : super(const PrivacyPolicyLoading());

  final PrivacyPolicyRemoteDataSource _remote;

  /// The discovery document's root-relative path.
  final String _endpoint;

  /// The app's current locale tag, read at each load.
  final String? Function() _acceptLanguage;

  /// The language the reader last picked, for [retry]. Null until they pick.
  String? _lang;

  /// Counts the reads, so an answer to an older one changes nothing.
  int _reads = 0;

  /// Reads the policy, in [lang] when the reader picked one.
  ///
  /// What shows while it reads depends on what showed: the first read shows
  /// [PrivacyPolicyLoading], and a read after an answer or a failure keeps
  /// that on screen, marked as waiting, so the control that was pressed stays
  /// where it is.
  ///
  /// Only the remote's own failures end in [PrivacyPolicyFailed]. Anything
  /// else, an [ArgumentError] from a caller's bug among it, propagates.
  Future<void> load({String? lang}) async {
    if (isClosed) return;
    _lang = lang;
    final read = ++_reads;
    emit(switch (state) {
      PrivacyPolicyLoaded(:final policy) => PrivacyPolicyLoaded(
        policy,
        switchingTo: lang ?? policy.language,
      ),
      PrivacyPolicyFailed() => const PrivacyPolicyFailed(retrying: true),
      PrivacyPolicyLoading() => const PrivacyPolicyLoading(),
    });

    final PrivacyPolicyState answer;
    try {
      answer = PrivacyPolicyLoaded(
        await _remote.fetchPrivacyPolicy(
          endpoint: _endpoint,
          lang: lang,
          acceptLanguage: _acceptLanguage(),
        ),
      );
    } on PrivacyPolicyRemoteException {
      return _answered(read, const PrivacyPolicyFailed());
    }
    _answered(read, answer);
  }

  /// Reads the policy again in the language the last [load] asked for. A
  /// retry pressed while one runs does nothing.
  Future<void> retry() async {
    if (state case PrivacyPolicyFailed(retrying: true)) return;
    await load(lang: _lang);
  }

  void _answered(int read, PrivacyPolicyState answer) {
    if (isClosed || read != _reads) return;
    emit(answer);
  }
}
