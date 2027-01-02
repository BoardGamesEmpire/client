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

/// The caller's access changed under the screen: the session kept a new
/// answer (#456). Internal.
final class PluginConsentAccessChanged extends PluginConsentEvent {
  const PluginConsentAccessChanged();
}

/// The user closed the banner reporting the last answer.
final class PluginConsentOutcomeDismissed extends PluginConsentEvent {
  const PluginConsentOutcomeDismissed();
}
