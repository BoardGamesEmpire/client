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

/// The server said what it can of the plugin, with an answer that may be on
/// its way and what became of the last one.
sealed class PluginConsentShown extends PluginConsentState {
  const PluginConsentShown({
    this.writing,
    this.outcome,
    this.answers = 0,
  });

  /// What to call the plugin.
  String get name;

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

  @override
  List<Object?> get props => [writing, outcome, answers];
}

/// The server can't read the plugin's manifest, so it says nothing of what the
/// plugin asks for or has (#801). A household or a user that has it on can
/// still switch it off, or it would run again once the manifest is put right.
final class PluginConsentUnreadable extends PluginConsentShown {
  const PluginConsentUnreadable({
    required this.slug,
    this.switchedOff = false,
    super.writing,
    super.outcome,
    super.answers,
  });

  final String slug;

  /// As [PluginConsentOutOfScope.switchedOff].
  final bool switchedOff;

  @override
  String get name => slug;

  @override
  List<Object?> get props => [...super.props, slug, switchedOff];
}

/// The plugin no longer serves this kind of unit, as after an update that made
/// it the server's alone (#801). All that is left to do here is to switch it
/// off.
final class PluginConsentOutOfScope extends PluginConsentShown {
  const PluginConsentOutOfScope({
    required this.surface,
    this.switchedOff = false,
    super.writing,
    super.outcome,
    super.answers,
  });

  final PluginConsentSurface surface;

  @override
  String get name => surface.displayName;

  /// Whether it is known to be off. The server says so only in answer to a
  /// switch-off, as it refuses to say where the plugin stands.
  final bool switchedOff;

  @override
  List<Object?> get props => [...super.props, surface, switchedOff];
}

/// What the plugin asks for, and where the unit's answers stand.
final class PluginConsentReady extends PluginConsentShown {
  const PluginConsentReady({
    required this.surface,
    required this.features,
    this.settings,
    super.writing,
    super.outcome,
    super.answers,
  });

  final PluginConsentSurface surface;

  @override
  String get name => surface.displayName;

  final PluginUnitFeatures features;

  /// What reading the unit's settings came to. Null for the server, whose
  /// settings have a page that reads them for itself.
  final PluginUnitSettings? settings;

  /// Whether the unit has the plugin switched off.
  bool get switchedOff => features.standing.state == PluginUnitState.off;

  /// Whether its page has a way to its settings. Ones that couldn't be read
  /// this time have a page that tries again.
  bool get opensSettings => switch (settings) {
    PluginUnitSettingsRead(:final settings) => settings != null,
    PluginUnitSettingsUnread() => true,
    PluginUnitSettingsRefused() || null => false,
  };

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

  /// Why [unit] can't switch the plugin on, or null when it can (#801). Only
  /// of use while it is switched off.
  PluginSwitchOnBlock? switchOnBlockFor(PluginUnit unit) {
    final permissions = surface.permissions;
    if (unit is PluginUserUnit &&
        !permissions.any((permission) => permission.decidableByUnit)) {
      return PluginSwitchOnBlock.asksNothing;
    }
    if (settings case PluginUnitSettingsRefused(:final code)) {
      return code == PluginRefusalCode.unitScope
          ? PluginSwitchOnBlock.scope
          : PluginSwitchOnBlock.settings;
    }
    // The server takes a switch-on without what others decide, whether or not
    // they can still allow it.
    final required = permissions.where(
      (permission) => permission.required && permission.decidableByUnit,
    );
    if (required.any((permission) => !permission.grantable)) {
      return PluginSwitchOnBlock.permission;
    }
    if (features.standing.dormancy == PluginDormancy.unavailable) {
      return PluginSwitchOnBlock.unavailable;
    }
    return required.any((permission) => !permission.answerable)
        ? PluginSwitchOnBlock.newerApp
        : null;
  }

  @override
  List<Object?> get props => [...super.props, surface, features, settings];
}

/// Why a household or a user can't switch a plugin on. All but [asksNothing]
/// and [newerApp] are a server admin's to fix, and never theirs (#801).
enum PluginSwitchOnBlock {
  /// It asks nothing of a user, so a user has nothing to switch on.
  asksNothing,

  /// It no longer serves this kind of unit.
  scope,

  /// Its settings can't be used by anybody.
  settings,

  /// It requires a permission of the unit's own that can't be allowed.
  permission,

  /// The server says that it can't run here, whatever the switches say.
  unavailable,

  /// It requires a permission whose risk this client can't show.
  newerApp,
}

/// What reading a household's or a user's settings came to.
sealed class PluginUnitSettings extends Equatable {
  const PluginUnitSettings();

  @override
  List<Object?> get props => [];
}

/// The settings, or null when the plugin has none for that kind of unit.
final class PluginUnitSettingsRead extends PluginUnitSettings {
  const PluginUnitSettingsRead(this.settings);

  final PluginSettings? settings;

  @override
  List<Object?> get props => [settings];
}

/// The server can't give them for a reason that only a server admin can
/// change: [PluginRefusalCode.unitScope] or
/// [PluginRefusalCode.settingsUnusable].
final class PluginUnitSettingsRefused extends PluginUnitSettings {
  const PluginUnitSettingsRefused(this.code);

  final PluginRefusalCode code;

  @override
  List<Object?> get props => [code];
}

/// They couldn't be read this time.
final class PluginUnitSettingsUnread extends PluginUnitSettings {
  const PluginUnitSettingsUnread();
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

/// Turning down what the plugin waits for.
final class PluginConsentDeclining extends PluginConsentWrite {
  const PluginConsentDeclining();
}

/// Switching the plugin on or off for the unit.
final class PluginConsentSwitching extends PluginConsentWrite {
  const PluginConsentSwitching({required this.on});

  final bool on;

  @override
  List<Object?> get props => [on];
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

/// The plugin is switched on or off for the unit, as was asked.
final class PluginConsentSwitched extends PluginConsentOutcome {
  const PluginConsentSwitched({required this.on});

  final bool on;

  @override
  List<Object?> get props => [on];
}

/// The plugin is switched on, by somebody else as far as anybody can tell, and
/// what was chosen and entered here to switch it on with isn't known to have
/// been saved.
final class PluginConsentSwitchedUnsaved extends PluginConsentOutcome {
  const PluginConsentSwitchedUnsaved({
    this.unconfirmed = false,
    this.issues = const [],
  });

  /// Whether it may have been saved: it was sent, and the answer was lost.
  final bool unconfirmed;

  /// What the server found wrong with the settings that were sent.
  final List<PluginSettingsIssue> issues;

  @override
  List<Object?> get props => [unconfirmed, issues];
}

/// The plugin isn't switched as was asked, and the server gave no reason.
final class PluginConsentNotSwitched extends PluginConsentOutcome {
  const PluginConsentNotSwitched({required this.on});

  /// What was asked for.
  final bool on;

  @override
  List<Object?> get props => [on];
}

/// A switch-off got no answer, and the server doesn't say where the plugin
/// stands: see [PluginConsentOutOfScope] and [PluginConsentUnreadable].
final class PluginConsentSwitchOffUnconfirmed extends PluginConsentOutcome {
  const PluginConsentSwitchOffUnconfirmed();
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
