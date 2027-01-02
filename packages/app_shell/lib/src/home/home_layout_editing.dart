import 'package:models/domain.dart';

/// A home page the Customize screen shows and changes (#1371), and where its
/// changes go.
abstract interface class HomeLayoutEditing {
  /// What is known of it, then again each time that changes. To listen again
  /// after an error reads it anew.
  Stream<HomeLayouts> watch();

  /// Makes [layout] the home page. Null goes back to the default.
  ///
  /// [adoption] is the [HomeLayouts.adoption] of what the change was made to.
  /// Completes with false, and nothing saved, when a layout from elsewhere
  /// has taken its place since.
  ///
  /// Completes once the change is taken, which may be before the server has
  /// it. Fails when it couldn't be.
  Future<bool> save(HomeLayout? layout, {required int adoption});

  /// Asks the server again. Its answer comes through [watch].
  void refresh();

  /// An event each time the newest save was taken, then couldn't be stored.
  /// [watch] has said the layout to go back to by then.
  Stream<void> get failures;
}
