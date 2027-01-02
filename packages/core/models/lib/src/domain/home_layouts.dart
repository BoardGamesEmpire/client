import 'package:equatable/equatable.dart';

import 'package:models/src/domain/home_layout.dart';

/// A home layout as the server holds it, with the version a write names to
/// replace it (#1371).
///
/// [layout] is null when the server holds one with no entry this app accepts.
/// There is nothing to show then, but there is still a version, which the next
/// write has to name.
final class VersionedHomeLayout extends Equatable {
  const VersionedHomeLayout({required this.layout, required this.version});

  final HomeLayout? layout;

  /// Opaque: sent back as it was read, and never worked out or compared with
  /// another for which is newer.
  final int version;

  @override
  List<Object?> get props => [layout, version];
}

/// What one read of the server found: the user's own home layout, and the
/// default a server admin designed for everyone without one (#1371). Each is
/// null when the server has none.
final class HomeLayoutRead extends Equatable {
  const HomeLayoutRead({
    this.own,
    this.serverDefault,
    this.ownWithheld = false,
  });

  final VersionedHomeLayout? own;
  final VersionedHomeLayout? serverDefault;

  /// The server refused to say whether the user has a layout of their own. So
  /// [own] is null, and doesn't mean that they have none.
  final bool ownWithheld;

  @override
  List<Object?> get props => [own, serverDefault, ownWithheld];
}

/// What this device knows of a user's home page (#1371).
final class HomeLayouts extends Equatable {
  const HomeLayouts({
    this.own,
    this.serverDefault,
    this.everRead = false,
    this.adoption = 0,
    this.dropped = 0,
  });

  /// The layout the user made, changes not sent yet included, or null while
  /// they follow the default.
  final HomeLayout? own;

  /// The server's default as last read, or null when it has none, or none was
  /// read yet.
  final HomeLayout? serverDefault;

  /// Whether a read of the server has ever landed on this device. Until one
  /// has, no layout may only mean that it isn't known.
  final bool everRead;

  /// Goes up each time a layout from elsewhere replaces [own]. Rows being
  /// edited came from the layout at one value of it, and a change made to
  /// them is out of date once it has moved.
  final int adoption;

  /// Goes up each time a change the user made here was dropped, unsent, for a
  /// layout from elsewhere.
  final int dropped;

  /// The layout Home draws: the user's own, or the server's default. Null for
  /// the app's own order.
  HomeLayout? get effective => own ?? serverDefault;

  @override
  List<Object?> get props => [own, serverDefault, everRead, adoption, dropped];
}
