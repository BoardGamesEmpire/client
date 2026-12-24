import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// What a plugin's page is showing (#238).
sealed class PluginDetailState extends Equatable {
  const PluginDetailState();

  @override
  List<Object?> get props => [];
}

/// The plugin is being read from the server, with nothing to show meanwhile.
final class PluginDetailLoading extends PluginDetailState {
  const PluginDetailLoading();
}

/// The server refused the read: the caller may not see plugins.
final class PluginDetailDenied extends PluginDetailState {
  const PluginDetailDenied();
}

/// The read failed for a reason that says nothing about access or about the
/// plugin. Retryable.
final class PluginDetailFailed extends PluginDetailState {
  const PluginDetailFailed();
}

/// The plugin isn't installed: never was, or was uninstalled.
final class PluginDetailGone extends PluginDetailState {
  const PluginDetailGone();
}

/// The server's plugin.
final class PluginDetailReady extends PluginDetailState {
  const PluginDetailReady({
    required this.plugin,
    this.mayManage = false,
    this.busy = false,
    this.outcome,
    this.answers = 0,
  });

  final InstalledPlugin plugin;

  /// Whether to offer the Server switch: the caller manages every plugin, as
  /// their access says now (#456). False while that is unknown.
  final bool mayManage;

  /// A change is on its way, or its answer is being read back.
  final bool busy;

  /// What the last change answered, until dismissed or until the next one
  /// answers.
  final PluginDetailOutcome? outcome;

  /// How many changes have answered, so that an [outcome] that repeats the
  /// last is told apart from it, and announced again.
  final int answers;

  @override
  List<Object?> get props => [plugin, mayManage, busy, outcome, answers];
}

/// How the last change ended, for the banner at the foot of the page.
enum PluginDetailOutcome {
  /// The server switch is on, as asked.
  switchedOn,

  /// The server switch is off, as asked.
  switchedOff,

  /// The server switch is still on, though the user asked for off.
  stayedOn,

  /// The server switch is still off, though the user asked for on.
  stayedOff,

  /// The server refused the change because of the user's role.
  refused,
}
