import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What is known of a plugin's permissions at one unit (#237).
sealed class PluginConsentState extends Equatable {
  const PluginConsentState();

  /// Whether an answer is under way, when no other can start. It can be with
  /// nothing to show, where a read failed before the answer was confirmed.
  bool get busy => false;

  @override
  List<Object?> get props => [];
}

/// They are being read from the server, with nothing to show meanwhile.
final class PluginConsentLoading extends PluginConsentState {
  const PluginConsentLoading({this.busy = false});

  @override
  final bool busy;

  @override
  List<Object?> get props => [busy];
}

/// The server refused the read: the caller may not see them.
final class PluginConsentDenied extends PluginConsentState {
  const PluginConsentDenied();
}

/// The plugin isn't installed: never was, or was uninstalled.
final class PluginConsentGone extends PluginConsentState {
  const PluginConsentGone();
}

/// They couldn't be read.
final class PluginConsentFailed extends PluginConsentState {
  const PluginConsentFailed({
    this.refusal,
    this.retrying = false,
    this.busy = false,
  });

  /// Why, where the server said so. Null for a failure that says nothing
  /// about the plugin.
  final PluginRefusal? refusal;

  /// Whether they are being read again, after a failure that is still shown.
  final bool retrying;

  @override
  final bool busy;

  @override
  List<Object?> get props => [refusal?.code, retrying, busy];
}

/// What the plugin asks for, and where the unit's answers stand.
final class PluginConsentReady extends PluginConsentState {
  const PluginConsentReady({
    required this.surface,
    required this.features,
    this.writing,
    this.outcome,
    this.answers = 0,
  });

  final PluginConsentSurface surface;

  final PluginUnitFeatures features;

  /// The answer on its way, or being read back. Null with none.
  final PluginConsentWrite? writing;

  @override
  bool get busy => writing != null;

  /// What became of the last answer, until dismissed or until the next one is
  /// reported. It stays while that one is under way.
  final PluginConsentOutcome? outcome;

  /// How many answers have been reported, so that an [outcome] that repeats
  /// the last is told apart from it, and announced again.
  final int answers;

  PluginConsentStanding get _consent => features.standing.consent;

  /// The required permissions the plugin doesn't have.
  List<PluginConsentEntry> get outstanding => [
    for (final entry in _lacking)
      if (_requires(entry)) entry,
  ];

  /// What the plugin asks for under [slug], if it does.
  PluginRequestedPermission? permissionOf(String slug) {
    for (final permission in surface.permissions) {
      if (permission.slug == slug) return permission;
    }
    return null;
  }

  /// Why the plugin doesn't have the permission [slug], or null when it does.
  PluginConsentEntry? entryOf(String slug) {
    for (final entry in _lacking) {
      if (entry.slug == slug) return entry;
    }
    return null;
  }

  /// Every permission the plugin doesn't have.
  List<PluginConsentEntry> get _lacking => [
    ..._consent.outstanding,
    ..._consent.optionalOff,
  ];

  /// Whether the plugin requires what [entry] is for. The surface says, as an
  /// answer is given on it, and the entry is from another read, which a change
  /// can come between.
  bool _requires(PluginConsentEntry entry) =>
      permissionOf(entry.slug)?.required ?? entry.required;

  /// The permission to answer for [entry], or null when this unit, or this
  /// client, can't.
  PluginRequestedPermission? answerableFor(PluginConsentEntry entry) {
    switch (entry.kind) {
      case PluginConsentKind.ungrantable ||
          PluginConsentKind.outstandingElsewhere ||
          PluginConsentKind.unknown:
        return null;
      case PluginConsentKind.neverAsked ||
          PluginConsentKind.refused ||
          PluginConsentKind.riskRaised:
        final permission = permissionOf(entry.slug);
        return (permission?.answerable ?? false) ? permission : null;
    }
  }

  /// Whether the unit could answer for the permission [slug] if this client
  /// knew its risk, or why it is lacking.
  bool needsNewerApp(String slug) {
    final permission = permissionOf(slug);
    if (permission == null ||
        !permission.decidableByUnit ||
        !permission.grantable) {
      return false;
    }
    return permission.riskLevel == RiskLevel.unknown ||
        entryOf(slug)?.kind == PluginConsentKind.unknown;
  }

  /// What one Accept allows: each of [outstanding] that can be answered here.
  List<PluginRequestedPermission> get acceptable => [
    for (final entry in outstanding) ?answerableFor(entry),
  ];

  /// The slugs of the optional permissions this unit decides or lacks. One
  /// whose risk has gone up is first, since it waits for an answer.
  List<String> get optional => <String>{
    for (final entry in _lacking)
      if (!_requires(entry) && entry.kind == PluginConsentKind.riskRaised)
        entry.slug,
    for (final permission in surface.permissions)
      if (!permission.required &&
          (permission.decidableByUnit || entryOf(permission.slug) != null))
        permission.slug,
    for (final entry in _lacking)
      if (!_requires(entry)) entry.slug,
  }.toList();

  /// The rest: what is allowed and required, and what others decide.
  List<PluginRequestedPermission> get settled {
    final shown = {for (final entry in outstanding) entry.slug, ...optional};
    return [
      for (final permission in surface.permissions)
        if (!shown.contains(permission.slug)) permission,
    ];
  }

  @override
  List<Object?> get props => [surface, features, writing, outcome, answers];
}

/// An answer on its way, so that the control that gave it is the one that says
/// it is busy.
sealed class PluginConsentWrite extends Equatable {
  const PluginConsentWrite();

  @override
  List<Object?> get props => [];
}

/// Answering what the plugin waits for.
final class PluginConsentReviewing extends PluginConsentWrite {
  const PluginConsentReviewing();
}

/// Allowing or refusing the optional permission [slug].
final class PluginConsentToggling extends PluginConsentWrite {
  const PluginConsentToggling(this.slug, {required this.granted});

  final String slug;
  final bool granted;

  @override
  List<Object?> get props => [slug, granted];
}

/// What became of the last answer, for the banner at the foot of the page.
sealed class PluginConsentOutcome extends Equatable {
  const PluginConsentOutcome();

  @override
  List<Object?> get props => [];
}

/// The server holds [answers], whether this answer set them or they already
/// stood.
final class PluginConsentRecorded extends PluginConsentOutcome {
  const PluginConsentRecorded(this.answers);

  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [answers];
}

/// The server doesn't hold all of [answers], and the plugin is as it was.
final class PluginConsentNotRecorded extends PluginConsentOutcome {
  const PluginConsentNotRecorded(this.answers);

  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [answers];
}

/// The plugin is no longer what [answers] were given for. Nothing was sent
/// again.
final class PluginConsentChangedMeanwhile extends PluginConsentOutcome {
  const PluginConsentChangedMeanwhile(this.answers);

  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [answers];
}

/// The server refused [answers], and says why.
final class PluginConsentRefusal extends PluginConsentOutcome {
  const PluginConsentRefusal(this.refusal, this.answers);

  final PluginRefusal refusal;

  final List<PluginConsentAnswer> answers;

  @override
  List<Object?> get props => [refusal.code, answers];
}

/// The server refused the answer because of the user's role.
final class PluginConsentForbidden extends PluginConsentOutcome {
  const PluginConsentForbidden();
}
