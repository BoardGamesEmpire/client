import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/access/read_allowed_since.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';

/// Drives a plugin's permissions at one unit: the server, a household or the
/// signed-in user (#237, #801).
///
/// Nothing is cached. What the plugin asks for and where its features stand
/// are read whenever the page opens, whenever it comes back into view, and
/// after every answer. So are the settings of a household or a user, which a
/// switch-on brings. Theirs are read in an order: whether the plugin is on,
/// and then what it has, so that nothing from before it was switched on is
/// taken for what it was switched on with.
///
/// ## What a household or a user can't read
///
/// The features of a plugin that no longer serves that kind of unit are
/// refused, and that is [PluginConsentOutOfScope]: it can still be switched
/// off. So can one whose manifest the server can't read, which it says with a
/// code of its own, and that is [PluginConsentUnreadable].
///
/// Settings that can't be used are refused too, and say why the plugin can't be
/// switched on. Settings that couldn't be read for any other reason fail the
/// page while the plugin is off, as a switch-on would leave them out, and not
/// while it is on, so that it can still be switched off. A read that is refused
/// for the caller, or finds the plugin gone, is that for the whole page,
/// whichever read says it, and where the others say less than all too.
///
/// ## An answer
///
/// One goes at a time, and is busy until both have been read back, so a second
/// press sends nothing. A read already out is dropped, as the server may have
/// answered it before it recorded the answer. One the page asks for meanwhile
/// waits: the read after the answer stands for it, and if that was already
/// out, another follows it.
///
/// An answer goes out with what was on screen when it was given, not with what
/// the bloc holds by then, so that the server can tell an answer to something
/// else. One confirmed after a read failed under the question goes out all the
/// same. It is never sent again by itself.
///
/// The banner reports what the read says, whether the answer was confirmed or
/// its confirmation was lost: a lost one may have been recorded, and two
/// people's answers can both be, the later one standing. A refusal is never
/// reported as a lost answer. One that means the plugin changed asks for a new
/// choice, and any other keeps its own words. A 404 or a 410 is the server's
/// last word, and nothing is read. If the read after an answer fails, the
/// report waits for the read that succeeds. A report is taken down once a
/// later read makes it untrue: the answers stand other than it says, one the
/// plugin changed under stands after all, or what couldn't be allowed can be.
///
/// ## Access
///
/// Only the server's unit has an `access`, as the session's answer covers
/// every plugin on the server and not one household's or user's. A refused
/// read is [PluginConsentDenied], which reads again once a changed answer
/// allows read, and so does anything read before an answer that took read
/// away. An answer refused for the user's role asks `access` again, and its
/// report goes once a new answer says that they manage every plugin, as no
/// read of the plugin can say that.
///
/// ## The switch of a household or a user
///
/// Switching on, switching off and declining a review each go as an answer
/// does. The report is whether the plugin is now as was asked, whoever made it
/// so, and what the server refused only while it isn't.
///
/// Somebody else can switch it on while a switch-on is being filled in, asked
/// about or sent. That it is on is then no news of what was chosen and entered
/// here, so the report is a success only where the read shows that all of it
/// stands, and [PluginConsentSwitchedUnsaved] otherwise. That holds for one the
/// server confirmed too, as others can change it before it is read back. A
/// secret is never read back, so one that was sent with a lost answer can't be
/// confirmed.
///
/// ## The page around it
///
/// `onChanged` runs once an answer has settled, whatever came of it, so that
/// the page reads its plugin again. It runs too when a read finds that the
/// plugin is gone or may not be seen, for a page that shows it still. A page
/// must not read this again in turn for that: each would set the other off for
/// as long as the server says the same.
class PluginConsentBloc extends Bloc<PluginConsentEvent, PluginConsentState> {
  PluginConsentBloc({
    required this._remote,
    required this._unit,
    required this._slug,
    this._onChanged,
    CallerAccessRepository? access,
    BgeLogger? logger,
  }) : _access = access,
       _readTaken = _takesRead(access?.current),
       _logger = logger ?? BgeLogger('bge.plugins.consent'),
       super(const PluginConsentLoading()) {
    on<PluginConsentLoadRequested>(_onLoadRequested);
    on<PluginConsentReviewed>(_onReviewed);
    on<PluginConsentToggled>(_onToggled);
    on<PluginConsentDeclined>(_onDeclined);
    on<PluginConsentSwitchedOn>(_onSwitchedOn);
    on<PluginConsentSwitchedOff>(_onSwitchedOff);
    on<PluginConsentDraftDropped>(_onDraftDropped);
    on<PluginConsentAccessChanged>(_onAccessChanged);
    on<PluginConsentOutcomeDismissed>(_onOutcomeDismissed);
    _accessChanges = access?.changes.listen((_) {
      if (!isClosed) add(const PluginConsentAccessChanged());
    });
  }

  final PluginUnitRemoteDataSource _remote;
  final PluginUnit _unit;
  final String _slug;
  final void Function()? _onChanged;
  final CallerAccessRepository? _access;
  final BgeLogger _logger;
  StreamSubscription<CallerAccess>? _accessChanges;

  /// Whether the last answer about access took read away.
  bool _readTaken;

  /// What is on screen, as the server last answered it. Null until a read
  /// succeeds, and again after one fails, is refused or finds the plugin gone.
  _Read? _shown;

  /// The answer in flight, until it has been read back.
  PluginConsentWrite? _writing;
  PluginConsentOutcome? _outcome;
  int _answers = 0;

  /// Whether the last answer was to switch the plugin on or off. Null for one
  /// that left its switch alone.
  bool? _aim;

  /// Whether the last switch-on was sent and its answer lost, so that the
  /// server may take it yet.
  bool _switchOnLost = false;

  /// Whether the server has said that the plugin is off, where no read does.
  bool _knownOff = false;

  /// What to report once all have been read after an answer. Null with no
  /// report owed. It answers null to a read that can't tell, and waits for the
  /// next.
  PluginConsentOutcome? Function(_Read read)? _report;

  /// Which read is the latest. An older one that answers late is dropped.
  int _readSequence = 0;

  /// Whether the page asked for a read since the last one went out.
  bool _readOwed = false;

  static bool _takesRead(CallerAccess? access) =>
      access != null &&
      access.isKnown &&
      !access.allows(ResourceType.plugin, AccessAction.read);

  bool get _mayManage =>
      _access?.current.extentOf(ResourceType.plugin, AccessAction.manage) ==
      AccessExtent.all;

  Future<void> _onLoadRequested(
    PluginConsentLoadRequested event,
    Emitter<PluginConsentState> emit,
  ) async {
    // The answer in flight reads when it is done.
    if (_writing != null) {
      _readOwed = true;
      return;
    }
    final found = await _read(emit);
    if (!found && !isClosed) _onChanged?.call();
  }

  Future<void> _onReviewed(
    PluginConsentReviewed event,
    Emitter<PluginConsentState> emit,
  ) => _answer(
    const PluginConsentReviewing(),
    event.shown,
    event.answers,
    () => _remote.reviewConsent(_unit, _slug, event.shown, event.answers),
    emit,
  );

  Future<void> _onToggled(
    PluginConsentToggled event,
    Emitter<PluginConsentState> emit,
  ) => _answer(
    PluginConsentToggling(event.answer.slug, granted: event.answer.granted),
    event.shown,
    [event.answer],
    () => _remote.toggleConsent(_unit, _slug, event.shown, event.answer),
    emit,
  );

  Future<void> _onDeclined(
    PluginConsentDeclined event,
    Emitter<PluginConsentState> emit,
  ) => _answer(
    const PluginConsentDeclining(),
    event.shown,
    event.answers,
    () => _remote.reviewConsent(_unit, _slug, event.shown, event.answers),
    emit,
    aim: false,
  );

  Future<void> _onSwitchedOn(
    PluginConsentSwitchedOn event,
    Emitter<PluginConsentState> emit,
  ) => _answer(
    const PluginConsentSwitching(on: true),
    event.shown,
    event.answers,
    () => _remote.switchOn(
      _unit,
      _slug,
      event.shown,
      event.answers,
      settings: event.settings,
    ),
    emit,
    aim: true,
    settings: event.settings,
  );

  /// Reports what the page dropped, as the plugin is on and nothing more of it
  /// will be sent.
  void _onDraftDropped(
    PluginConsentDraftDropped event,
    Emitter<PluginConsentState> emit,
  ) {
    final held = _shown;
    if (held == null || _writing != null || _isOn(held) != true) return;
    _reportUnsent(
      emit,
      saved: !event.settingsEdited && _stands(held, event.answers),
    );
  }

  /// Reports a switch-on that isn't sent, as the plugin is on already. One sent
  /// before it, whose answer was lost, may be what switched it on.
  void _reportUnsent(Emitter<PluginConsentState> emit, {required bool saved}) {
    _aim = true;
    _outcome = saved
        ? const PluginConsentSwitched(on: true)
        : PluginConsentSwitchedUnsaved(unconfirmed: _switchOnLost);
    _switchOnLost = false;
    _answers++;
    _emitReady(emit);
  }

  Future<void> _onSwitchedOff(
    PluginConsentSwitchedOff event,
    Emitter<PluginConsentState> emit,
  ) async {
    await _answer(
      const PluginConsentSwitching(on: false),
      null,
      const [],
      () async {
        try {
          await _remote.switchOff(_unit, _slug);
        } on PluginRefusedException catch (error) {
          // Off is what was asked for.
          if (error.refusal.code != PluginRefusalCode.neverSwitchedOn) rethrow;
        }
        _knownOff = true;
      },
      emit,
      aim: false,
    );
  }

  /// Sends [answers] and settles what came of them, as [PluginConsentBloc]
  /// says under An answer. With an [aim], they are to leave the plugin
  /// switched on or off, and [settings] go with them. [shown] is what they were
  /// given on, null for a switch-off, which answers nothing.
  Future<void> _answer(
    PluginConsentWrite write,
    PluginConsentSurface? shown,
    List<PluginConsentAnswer> answers,
    Future<void> Function() send,
    Emitter<PluginConsentState> emit, {
    bool? aim,
    PluginSettingsWrite? settings,
  }) async {
    if (_writing != null) return;
    final held = _shown;
    // There already, or a review or a toggle with nothing to say.
    if (held != null && aim != null && _isOn(held) == aim) {
      // It went on while they were asked to confirm this.
      if (aim) {
        _reportUnsent(
          emit,
          saved: _stands(held, answers) && _settingsStand(held, settings),
        );
      }
      return;
    }
    if (write is! PluginConsentSwitching && answers.isEmpty) return;
    _writing = write;
    _aim = aim;
    _switchOnLost = false;
    _readSequence++;
    _emitReady(emit);
    _emitReading(emit);

    final sentUnder = _access?.current;
    var gone = false;
    var confirmed = false;
    PluginConsentOutcome? verdict(_Read read) {
      if (aim == true && _isOn(read) == true) {
        // On by this, or by somebody else before or since.
        return _stands(read, answers) &&
                _settingsStand(read, settings, confirmed: confirmed)
            ? const PluginConsentSwitched(on: true)
            : const PluginConsentSwitchedUnsaved(unconfirmed: true);
      }
      return _verdict(read, shown, answers, aim);
    }

    _report = verdict;
    try {
      await send();
      confirmed = true;
    } on PluginForbiddenException {
      unawaited(_access?.refresh());
      _report = (read) => _mayManage && !identical(_access?.current, sentUnder)
          ? verdict(read)
          : const PluginConsentForbidden();
    } on PluginNotFoundException {
      gone = true;
    } on PluginUninstalledException {
      gone = true;
    } on PluginRefusedException catch (error) {
      final outcome = _refused(error.refusal, answers);
      _report = (read) {
        // A read that has the permissions says more than that they couldn't be
        // read.
        if (error.refusal.code == PluginRefusalCode.manifestUnreadable &&
            read.surface != null) {
          return verdict(read);
        }
        if (aim == null || _isOn(read) != aim) return outcome;
        return !aim ||
                (_stands(read, answers) && _settingsStand(read, settings))
            ? PluginConsentSwitched(on: aim)
            : PluginConsentSwitchedUnsaved(
                issues: error.refusal.settingsIssues,
              );
      };
    } on Object catch (error, stackTrace) {
      _switchOnLost = aim ?? false;
      _logger.warn(
        'Plugin consent answer failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (isClosed) return;
    if (gone) {
      _leave(emit, const PluginConsentGone());
    } else {
      await _read(emit);
      if (isClosed) return;
      if (_readOwed) add(const PluginConsentLoadRequested());
    }
    _onChanged?.call();
  }

  /// What a read after [answers] says became of them, or null when it can't
  /// tell. [shown] is what they were given on.
  PluginConsentOutcome? _verdict(
    _Read all,
    PluginConsentSurface? shown,
    List<PluginConsentAnswer> answers,
    bool? aim,
  ) {
    final read = all.surface;
    if (aim != null) {
      final on = _isOn(all);
      if (on == aim) return PluginConsentSwitched(on: aim);
      if (on == null) {
        return aim ? null : const PluginConsentSwitchOffUnconfirmed();
      }
      // Nothing that changed about the plugin keeps it from going off.
      if (answers.isEmpty && !aim) {
        return const PluginConsentNotSwitched(on: false);
      }
    } else if (read != null && _holds(read, answers)) {
      return PluginConsentRecorded(answers);
    }
    if (read == null || shown == null) return null;
    final changed =
        read.manifestSha256 != shown.manifestSha256 ||
        answers.any(
          (answer) =>
              _permissionIn(read, answer.slug)?.riskLevel != answer.shownRisk,
        );
    return changed
        ? PluginConsentChangedMeanwhile(answers)
        : aim == null
        ? PluginConsentNotRecorded(answers)
        : PluginConsentNotSwitched(on: aim);
  }

  /// Whether the unit has the plugin switched on, as [read] has it. Null where
  /// the server doesn't say.
  bool? _isOn(_Read read) => switch (read.features) {
    null => _knownOff ? false : null,
    final features => features.standing.state != PluginUnitState.off,
  };

  static PluginConsentOutcome _refused(
    PluginRefusal refusal,
    List<PluginConsentAnswer> answers,
  ) => switch (refusal.code) {
    PluginRefusalCode.consentStale ||
    PluginRefusalCode.consentRequiredSet ||
    PluginRefusalCode.consentAnswer ||
    PluginRefusalCode.unitOff ||
    PluginRefusalCode.settingsUndeclared ||
    // Read again in a language the server still has, and replaced while
    // the answer was judged.
    PluginRefusalCode.consentLocale ||
    PluginRefusalCode.pluginChanged => PluginConsentChangedMeanwhile(answers),
    _ => PluginConsentRefusal(refusal, answers),
  };

  /// Whether the server holds every one of [answers], as [read] has it.
  static bool _holds(
    PluginConsentSurface read,
    List<PluginConsentAnswer> answers,
  ) => answers.every(
    (answer) =>
        _permissionIn(read, answer.slug)?.decision ==
        (answer.granted
            ? PluginConsentDecision.granted
            : PluginConsentDecision.denied),
  );

  /// Whether the plugin is allowed what [answers] allow and nothing that they
  /// refuse, which it isn't either where nobody has answered.
  static bool _stands(_Read read, List<PluginConsentAnswer> answers) {
    final surface = read.surface;
    return surface != null &&
        answers.every(
          (answer) =>
              (_permissionIn(surface, answer.slug)?.decision ==
                  PluginConsentDecision.granted) ==
              answer.granted,
        );
  }

  /// Whether [read] shows that the unit has the settings that were [sent].
  /// With the write [confirmed], what no read can show is taken as saved, and
  /// a document that reads otherwise has been replaced since.
  static bool _settingsStand(
    _Read read,
    PluginSettingsWrite? sent, {
    bool confirmed = false,
  }) {
    if (sent == null) return true;
    if (sent.secrets.isNotEmpty && !confirmed) return false;
    final document = sent.config;
    if (document == null) return true;
    return switch (read.settings) {
      PluginUnitSettingsRead(:final settings?) =>
        const DeepCollectionEquality().equals(settings.config, document),
      _ => confirmed,
    };
  }

  static PluginRequestedPermission? _permissionIn(
    PluginConsentSurface surface,
    String slug,
  ) => surface.permissions.where((p) => p.slug == slug).firstOrNull;

  /// Reads them all and shows what came of it, which ends an answer that was
  /// waiting for it. False when the plugin is gone or may not be seen.
  Future<bool> _read(Emitter<PluginConsentState> emit) async {
    final read = ++_readSequence;
    final sentUnder = _access?.current;
    _readOwed = false;
    _emitReading(emit);
    bool dropped() => read != _readSequence || isClosed;
    try {
      final found = await _fetch();
      if (dropped()) return true;
      _writing = null;
      _shown = found;
      if (found.features != null) _knownOff = false;
      if (_report case final report?) {
        _outcome = report(found);
        if (_outcome != null) {
          _report = null;
          _answers++;
        }
      } else if (_contradicts(_outcome, found)) {
        _outcome = null;
      }
      _emitReady(emit);
      return true;
    } on PluginForbiddenException {
      if (dropped()) return true;
      _leave(emit, const PluginConsentDenied());
      if (readAllowedSince(_access, sentUnder)) {
        add(const PluginConsentLoadRequested());
      }
      return false;
    } on PluginNotFoundException {
      if (dropped()) return true;
      _leave(emit, const PluginConsentGone());
      return false;
    } on PluginUninstalledException {
      if (dropped()) return true;
      _leave(emit, const PluginConsentGone());
      return false;
    } on Object catch (error, stackTrace) {
      if (dropped()) return true;
      _logger.warn(
        'Plugin consent read failed',
        error: error,
        stackTrace: stackTrace,
      );
      _writing = null;
      _shown = null;
      emit(
        PluginConsentFailed(
          refusal: error is PluginRefusedException ? error.refusal : null,
        ),
      );
      return true;
    }
  }

  Future<_Read> _fetch() async {
    if (_unit is! PluginServerUnit) return _fetchOfUnit();
    final surfaceRead = _remote.fetchConsent(_unit, _slug);
    // Not awaited until the one before has answered, and never where that
    // fails.
    final featuresRead = _fetchFeatures()..ignore();
    return (
      surface: await surfaceRead,
      features: await featuresRead,
      settings: null,
    );
  }

  /// Reads the features first, and the rest once they are in. They say whether
  /// the plugin is on, and somebody else can switch it on between two reads:
  /// permissions or settings from before that would pass for what it was
  /// switched on with.
  Future<_Read> _fetchOfUnit() async {
    final features = await _unlessUnreadable(_fetchFeatures);
    final surfaceRead = _unlessUnreadable(
      () => _remote.fetchConsent(_unit, _slug),
    )..ignore();
    // Awaited first, whatever the others say: it throws only what the whole
    // page is then, and a member of a household who may read the rest can be
    // refused the settings alone.
    final settings = await _fetchSettings();
    final surface = (await surfaceRead).value;
    if (!features.readable || surface == null) {
      return (surface: null, features: null, settings: null);
    }
    // Where it has no features here it has no settings, for the same reason.
    final unitFeatures = features.value;
    if (unitFeatures == null) {
      return (surface: surface, features: null, settings: null);
    }
    if (settings is PluginUnitSettingsUnread &&
        unitFeatures.standing.state == PluginUnitState.off) {
      throw const _SettingsUnread();
    }
    return (surface: surface, features: unitFeatures, settings: settings);
  }

  /// What [read] answers, or that the server can't read the manifest.
  static Future<({bool readable, T? value})> _unlessUnreadable<T>(
    Future<T> Function() read,
  ) async {
    try {
      return (readable: true, value: await read());
    } on PluginRefusedException catch (error) {
      if (error.refusal.code != PluginRefusalCode.manifestUnreadable) rethrow;
      return (readable: false, value: null);
    }
  }

  /// Null when the plugin no longer serves this kind of unit.
  Future<PluginUnitFeatures?> _fetchFeatures() async {
    try {
      return await _remote.fetchFeatures(_unit, _slug);
    } on PluginRefusedException catch (error) {
      if (_unit is PluginServerUnit ||
          error.refusal.code != PluginRefusalCode.unitScope) {
        rethrow;
      }
      return null;
    }
  }

  Future<PluginUnitSettings> _fetchSettings() async {
    try {
      return PluginUnitSettingsRead(await _remote.fetchSettings(_unit, _slug));
    } on PluginForbiddenException {
      rethrow;
    } on PluginNotFoundException {
      rethrow;
    } on PluginUninstalledException {
      rethrow;
    } on PluginRefusedException catch (error, stackTrace) {
      final code = error.refusal.code;
      if (code == PluginRefusalCode.unitScope ||
          code == PluginRefusalCode.settingsUnusable) {
        return PluginUnitSettingsRefused(code);
      }
      return _settingsUnread(error, stackTrace);
    } on Object catch (error, stackTrace) {
      return _settingsUnread(error, stackTrace);
    }
  }

  PluginUnitSettings _settingsUnread(Object error, StackTrace stackTrace) {
    _logger.warn(
      'Plugin settings read failed',
      error: error,
      stackTrace: stackTrace,
    );
    return const PluginUnitSettingsUnread();
  }

  /// Whether [all] makes [outcome] untrue, as after somebody else has answered
  /// or put the plugin right since. Of a role, no read says anything.
  bool _contradicts(PluginConsentOutcome? outcome, _Read all) {
    final read = all.surface;
    final on = _isOn(all);
    // What kept the plugin from being switched as asked no longer does.
    if (_aim != null &&
        outcome != null &&
        outcome is! PluginConsentSwitched &&
        outcome is! PluginConsentSwitchedUnsaved) {
      if (on == _aim) return true;
    }
    // Nothing can be said of a permission that isn't known.
    if (read == null) {
      return switch (outcome) {
        PluginConsentRecorded() ||
        PluginConsentNotRecorded() ||
        PluginConsentChangedMeanwhile() => true,
        PluginConsentSwitched(on: true) ||
        PluginConsentSwitchedUnsaved() => on == false,
        _ => false,
      };
    }
    return switch (outcome) {
      PluginConsentRecorded(:final answers) => !_holds(read, answers),
      PluginConsentNotRecorded(:final answers) => _holds(read, answers),
      // A switch's answers can stand with the plugin switched the other way.
      PluginConsentChangedMeanwhile(:final answers) =>
        _aim == null && _holds(read, answers),
      PluginConsentSwitched(on: final switchedOn) =>
        on != null && on != switchedOn,
      PluginConsentSwitchedUnsaved() => on == false,
      PluginConsentRefusal(:final refusal, :final answers) => _putRight(
        refusal.code,
        answers,
        read,
        all,
      ),
      PluginConsentNotSwitched() ||
      PluginConsentSwitchOffUnconfirmed() ||
      PluginConsentForbidden() ||
      null => false,
    };
  }

  /// Whether [read], with what it says is asked for in [surface], says that
  /// what the server refused with [code] no longer stands. Refusals that no
  /// read speaks of stay until they are dismissed.
  bool _putRight(
    PluginRefusalCode code,
    List<PluginConsentAnswer> answers,
    PluginConsentSurface surface,
    _Read read,
  ) {
    final permissions = surface.permissions;
    return switch (code) {
      PluginRefusalCode.consentUngrantable => answers.every(
        (answer) => _permissionIn(surface, answer.slug)?.grantable ?? true,
      ),
      PluginRefusalCode.consentNoUserScope => permissions.any(
        (permission) => permission.decidableByUnit,
      ),
      PluginRefusalCode.unitScope => read.features != null,
      PluginRefusalCode.neverSwitchedOn => _isOn(read) ?? false,
      // A server's settings that don't fit keep the plugin from running for
      // everybody, which is what a household or a user reads of them.
      PluginRefusalCode.serverSettingsRequired =>
        read.features?.standing.dormancy != PluginDormancy.unavailable,
      PluginRefusalCode.settingsUnusable =>
        read.settings is PluginUnitSettingsRead,
      // It was read.
      PluginRefusalCode.manifestUnreadable => true,
      _ => false,
    };
  }

  /// Ends on [state], with nothing left to show or to report.
  void _leave(Emitter<PluginConsentState> emit, PluginConsentState state) {
    _writing = null;
    _shown = null;
    _report = null;
    _outcome = null;
    emit(state);
  }

  void _onAccessChanged(
    PluginConsentAccessChanged event,
    Emitter<PluginConsentState> emit,
  ) {
    final readTaken = _readTaken;
    _readTaken = _takesRead(_access?.current);
    if ((readTaken || state is PluginConsentDenied) &&
        (_access?.current.allows(ResourceType.plugin, AccessAction.read) ??
            false)) {
      add(const PluginConsentLoadRequested());
    }
    if (_outcome is PluginConsentForbidden && _mayManage) {
      _outcome = null;
      _emitReady(emit);
    }
  }

  void _onOutcomeDismissed(
    PluginConsentOutcomeDismissed event,
    Emitter<PluginConsentState> emit,
  ) {
    _outcome = null;
    _emitReady(emit);
  }

  void _emitReady(Emitter<PluginConsentState> emit) {
    final shown = _shown;
    if (shown == null) return;
    emit(switch (shown) {
      (surface: null, features: _, settings: _) => PluginConsentUnreadable(
        slug: _slug,
        switchedOff: _knownOff,
        writing: _writing,
        outcome: _outcome,
        answers: _answers,
      ),
      (:final surface?, features: null, settings: _) => PluginConsentOutOfScope(
        surface: surface,
        switchedOff: _knownOff,
        writing: _writing,
        outcome: _outcome,
        answers: _answers,
      ),
      (:final surface?, :final features?, :final settings) =>
        PluginConsentReady(
          surface: surface,
          features: features,
          settings: settings,
          writing: _writing,
          outcome: _outcome,
          answers: _answers,
        ),
    });
  }

  /// Says that both are on their way, where there is nothing to show until
  /// they are here, and whether an answer is too.
  void _emitReading(Emitter<PluginConsentState> emit) {
    if (_shown != null) return;
    emit(switch (state) {
      PluginConsentFailed(:final refusal) => PluginConsentFailed(
        refusal: refusal,
        retrying: true,
        busy: _writing != null,
      ),
      _ => PluginConsentLoading(busy: _writing != null),
    });
  }

  @override
  Future<void> close() {
    // Not awaited first, so that the bloc reads as closed from the turn this
    // starts in.
    unawaited(_accessChanges?.cancel());
    return super.close();
  }
}

/// What one read answered. [PluginConsentBloc] says what it means for
/// `features` to be null. `surface` is null too where the manifest can't be
/// read, and `settings` are null with the features and for the server.
typedef _Read = ({
  PluginConsentSurface? surface,
  PluginUnitFeatures? features,
  PluginUnitSettings? settings,
});

/// The settings of a plugin that is switched off couldn't be read, which has
/// been logged.
class _SettingsUnread implements Exception {
  const _SettingsUnread();
}
