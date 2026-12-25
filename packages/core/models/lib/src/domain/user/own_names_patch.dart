import 'package:equatable/equatable.dart';

import 'package:models/src/domain/system_settings/system_settings_patch.dart';

/// The changes to the caller's own first and last name (#1478). A null field
/// is left as it is, and `SettingValue.clear` leaves the user without that
/// name.
///
/// Neither changes the display name or the username.
final class OwnNamesPatch extends Equatable {
  const OwnNamesPatch({this.firstName, this.lastName});

  final SettingValue<String>? firstName;
  final SettingValue<String>? lastName;

  /// Whether nothing is being changed.
  bool get isEmpty => firstName == null && lastName == null;

  /// Prints the type alone: a log keeps what it prints, and these are a
  /// person's names.
  @override
  bool? get stringify => false;

  @override
  List<Object?> get props => [firstName, lastName];
}
