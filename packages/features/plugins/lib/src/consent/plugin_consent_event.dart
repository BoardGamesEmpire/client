import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Events of `PluginConsentBloc`.
sealed class PluginConsentEvent extends Equatable {
  const PluginConsentEvent();

  @override
  List<Object?> get props => [];
}

/// Read what the plugin asks for from the server: on opening, on retry, on
/// coming back into view, and after the page has changed the plugin some
/// other way.
final class PluginConsentLoadRequested extends PluginConsentEvent {
  const PluginConsentLoadRequested();
}

/// The user answered what the plugin waits for, all at once. Allowing a
/// Critical permission has been confirmed by now.
final class PluginConsentReviewed extends PluginConsentEvent {
  const PluginConsentReviewed({required this.shown, required this.answers});

  /// What was on screen when they answered, which may be older than what the
  /// bloc holds by now.
  final PluginConsentSurface shown;

  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [shown, answers];
}

/// A household or a user pre-consented to what a staged update adds, all at
/// once. Allowing a Critical permission has been confirmed by now.
final class PluginConsentPreConsented extends PluginConsentEvent {
  const PluginConsentPreConsented({
    required this.shown,
    required this.answers,
  });

  /// The staged version's surface, as it was on screen when they agreed.
  final PluginConsentSurface shown;

  /// An allowance of each permission that can be agreed to here.
  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [shown, answers];
}

/// The user allowed or refused one optional permission. Allowing a Critical
/// one has been confirmed by now.
final class PluginConsentToggled extends PluginConsentEvent {
  const PluginConsentToggled({required this.shown, required this.answer});

  /// As for [PluginConsentReviewed.shown].
  final PluginConsentSurface shown;

  final PluginConsentAnswer answer;

  @override
  List<Object?> get props => [shown, answer];
}

/// A household or a user turned down what the plugin waits for, which switches
/// it off there. They have been told so and have confirmed it by now.
final class PluginConsentDeclined extends PluginConsentEvent {
  const PluginConsentDeclined({required this.shown, required this.answers});

  /// As for [PluginConsentReviewed.shown].
  final PluginConsentSurface shown;

  /// A refusal of each permission that can be answered here.
  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [shown, answers];
}

/// A household or a user switched the plugin on, with an answer to what it
/// asks and the settings that go with it. Allowing a Critical permission has
/// been confirmed by now.
final class PluginConsentSwitchedOn extends PluginConsentEvent {
  const PluginConsentSwitchedOn({
    required this.shown,
    required this.answers,
    this.settings,
  });

  /// As for [PluginConsentReviewed.shown].
  final PluginConsentSurface shown;

  final List<PluginConsentAnswer> answers;

  /// Null where there is nothing to save. Compared by identity, so that no
  /// secret of it is ever printed.
  final PluginSettingsWrite? settings;

  @override
  List<Object?> get props => [shown, answers, identityHashCode(settings)];
}

/// A read found the plugin switched on while a household or a user was still
/// choosing what to switch it on with, which the page has dropped.
final class PluginConsentDraftDropped extends PluginConsentEvent {
  const PluginConsentDraftDropped({
    required this.answers,
    required this.settingsEdited,
  });

  /// An answer for each permission that was chosen other than it stood.
  final List<PluginConsentAnswer> answers;

  /// Whether a setting or a secret had been entered.
  final bool settingsEdited;

  @override
  List<Object?> get props => [answers, settingsEdited];
}

/// A household or a user switched the plugin off, and has confirmed it by now.
final class PluginConsentSwitchedOff extends PluginConsentEvent {
  const PluginConsentSwitchedOff();
}

/// The other reads are in, and the staged update they name is to be read.
/// Internal.
final class PluginConsentUpdateReadRequested extends PluginConsentEvent {
  const PluginConsentUpdateReadRequested({
    required this.read,
    required this.again,
  });

  /// Which read asked, as one that has been overtaken is dropped.
  final int read;

  /// Whether everything is being read a second time, an update having been
  /// named and then not found.
  final bool again;

  @override
  List<Object?> get props => [read, again];
}

/// The caller's access changed under the screen: the session kept a new
/// answer (#456). Internal.
final class PluginConsentAccessChanged extends PluginConsentEvent {
  const PluginConsentAccessChanged();
}

/// The user closed the banner reporting the last answer.
final class PluginConsentOutcomeDismissed extends PluginConsentEvent {
  const PluginConsentOutcomeDismissed();
}
