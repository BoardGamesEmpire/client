import 'package:flutter/foundation.dart';

/// What a failed bootstrap or server connect was about, as far as the user
/// can act on it (#55).
///
/// Each `PlatformBootstrap` sorts its own errors into one of these with
/// `classifyFailure`, unwrapping the wrappers its storage puts around them.
/// The shell words the kind. It never sees the storage types behind it.
@immutable
sealed class FailureKind {
  const FailureKind();
}

/// The local data was saved by a newer version of the app than this one, so
/// this version refuses it rather than open it (#55).
///
/// The numbers are local schema versions: [onDisk] is what the data was
/// saved at and [supported] the newest this app reads. They are shown to the
/// user as they are.
final class LocalDataTooNew extends FailureKind {
  const LocalDataTooNew({required this.onDisk, required this.supported});

  /// The schema version the local data was saved at.
  final int onDisk;

  /// The newest schema version this app reads.
  final int supported;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LocalDataTooNew &&
          other.onDisk == onDisk &&
          other.supported == supported;

  @override
  int get hashCode => Object.hash(LocalDataTooNew, onDisk, supported);

  @override
  String toString() =>
      'LocalDataTooNew(onDisk: $onDisk, supported: $supported)';
}

/// Any failure that is not [LocalDataTooNew].
final class OtherFailure extends FailureKind {
  const OtherFailure();

  @override
  bool operator ==(Object other) => other is OtherFailure;

  @override
  int get hashCode => (OtherFailure).hashCode;

  @override
  String toString() => 'OtherFailure()';
}
