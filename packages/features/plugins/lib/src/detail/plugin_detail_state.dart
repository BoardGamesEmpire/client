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
    this.offersSettings = false,
    this.writing,
    this.outcome,
    this.answers = 0,
  });

  final InstalledPlugin plugin;

  /// Whether to offer the Server switch and the choice of execution mode: the
  /// caller manages every plugin, as their access says now (#456). False while
  /// that is unknown.
  final bool mayManage;

  /// Whether to offer the row that opens the plugin's settings (#1241): the
  /// caller manages plugins, and the installed version has some, or the read
  /// of them failed. False until they have been read once.
  final bool offersSettings;

  /// The change on its way, or whose answer is being read back. Null with
  /// none.
  final PluginDetailWrite? writing;

  /// Whether a change is under way, when no other can start.
  bool get busy => writing != null;

  /// What the last change answered, until dismissed or until the next one
  /// answers.
  final PluginDetailOutcome? outcome;

  /// How many changes have answered, so that an [outcome] that repeats the
  /// last is told apart from it, and announced again.
  final int answers;

  @override
  List<Object?> get props => [
    plugin,
    mayManage,
    offersSettings,
    writing,
    outcome,
    answers,
  ];
}

/// A change a plugin's page makes, so that the control that started it is the
/// one that says it is busy.
enum PluginDetailWrite {
  /// Turning the Server switch.
  serverSwitch,

  /// Choosing the execution mode.
  executionMode,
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

  /// The choice of execution mode is as asked.
  modeChanged,

  /// The choice of execution mode is not what the user asked for.
  modeKept,

  /// The plugin is of a kind that can't run in a process of its own.
  modeUnsupported,

  /// The server refused the change because of the user's role.
  refused,
}
