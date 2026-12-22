import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';

/// The errors [linkUsernameControl] sets beyond reactive_forms' own.
abstract final class LinkUsernameErrors {
  /// The username is longer than
  /// [UpstreamAccountRemoteDataSource.maxUsernameLength].
  static const tooLong = 'linkUsernameTooLong';

  /// The username holds a NUL character, which the server never takes in one.
  /// Pasted text can bring one in unseen.
  static const nul = 'linkUsernameNul';
}

/// The control behind the BoardGameGeek username field (#1051).
///
/// A username is required, and is at most
/// [UpstreamAccountRemoteDataSource.maxUsernameLength] characters once
/// `trim()` has taken the spaces off its ends, as the remote trims it before
/// sending. They are counted the server's way (`serverStringLength`), so this
/// takes what the server takes.
///
/// A username with nothing in it, or only spaces, has
/// `ValidationMessage.required`: reactive_forms trims a string before it
/// checks.
FormControl<String> linkUsernameControl() => FormControl<String>(
  validators: [
    Validators.required,
    Validators.delegate(_notTooLong),
    Validators.delegate(_noNul),
  ],
);

Map<String, dynamic>? _notTooLong(AbstractControl<dynamic> control) {
  final value = control.value;
  final trimmed = value is String ? value.trim() : '';
  return serverStringLength(trimmed) >
          UpstreamAccountRemoteDataSource.maxUsernameLength
      ? <String, dynamic>{LinkUsernameErrors.tooLong: true}
      : null;
}

Map<String, dynamic>? _noNul(AbstractControl<dynamic> control) {
  final value = control.value;
  return value is String && value.contains('\u{0}')
      ? <String, dynamic>{LinkUsernameErrors.nul: true}
      : null;
}
