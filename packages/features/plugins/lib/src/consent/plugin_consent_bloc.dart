import 'dart:async';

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
/// are read together, whenever the page opens, whenever it comes back into
/// view, and after every answer.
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

  /// What to report once both have been read after an answer. Null with no
  /// report owed.
  PluginConsentOutcome Function(PluginConsentSurface read)? _report;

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

  /// Sends [answers] and settles what came of them, as [PluginConsentBloc]
  /// says under An answer.
  Future<void> _answer(
    PluginConsentWrite write,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers,
    Future<void> Function() send,
    Emitter<PluginConsentState> emit,
  ) async {
    if (_writing != null || answers.isEmpty) return;
    _writing = write;
    _readSequence++;
    _emitReady(emit);
    _emitReading(emit);

    final sentUnder = _access?.current;
    var gone = false;
    _report = (read) => _verdict(read, shown, answers);
    try {
      await send();
    } on PluginForbiddenException {
      unawaited(_access?.refresh());
      _report = (read) => _mayManage && !identical(_access?.current, sentUnder)
          ? _verdict(read, shown, answers)
          : const PluginConsentForbidden();
    } on PluginNotFoundException {
      gone = true;
    } on PluginUninstalledException {
      gone = true;
    } on PluginRefusedException catch (error) {
      final outcome = _refused(error.refusal, answers);
      _report = (_) => outcome;
    } on Object catch (error, stackTrace) {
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

  /// What a read after [answers] says became of them. [shown] is what they
  /// were given on.
  static PluginConsentOutcome _verdict(
    PluginConsentSurface read,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers,
  ) {
    if (_holds(read, answers)) return PluginConsentRecorded(answers);
    final changed =
        read.manifestSha256 != shown.manifestSha256 ||
        answers.any(
          (answer) =>
              _permissionIn(read, answer.slug)?.riskLevel != answer.shownRisk,
        );
    return changed
        ? PluginConsentChangedMeanwhile(answers)
        : PluginConsentNotRecorded(answers);
  }

  static PluginConsentOutcome _refused(
    PluginRefusal refusal,
    List<PluginConsentAnswer> answers,
  ) => switch (refusal.code) {
    PluginRefusalCode.consentStale ||
    PluginRefusalCode.consentRequiredSet ||
    PluginRefusalCode.consentAnswer ||
    PluginRefusalCode.unitOff ||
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

  static PluginRequestedPermission? _permissionIn(
    PluginConsentSurface surface,
    String slug,
  ) => surface.permissions.where((p) => p.slug == slug).firstOrNull;

  /// Reads both and shows what came of it, which ends an answer that was
  /// waiting for it. False when the plugin is gone or may not be seen.
  Future<bool> _read(Emitter<PluginConsentState> emit) async {
    final read = ++_readSequence;
    final sentUnder = _access?.current;
    _readOwed = false;
    _emitReading(emit);
    bool dropped() => read != _readSequence || isClosed;
    try {
      final (surface, features) = await _fetch();
      if (dropped()) return true;
      _writing = null;
      _shown = (surface: surface, features: features);
      if (_report case final report?) {
        _report = null;
        _outcome = report(surface);
        _answers++;
      } else if (_contradicts(_outcome, surface)) {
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

  Future<(PluginConsentSurface, PluginUnitFeatures)> _fetch() async {
    final surface = _remote.fetchConsent(_unit, _slug);
    // Not awaited until the other has answered, and never where that fails.
    final features = _remote.fetchFeatures(_unit, _slug)..ignore();
    return (await surface, await features);
  }

  /// Whether [read] makes [outcome] untrue, as after somebody else has answered
  /// or put the plugin right since. Of a role, no read says anything.
  static bool _contradicts(
    PluginConsentOutcome? outcome,
    PluginConsentSurface read,
  ) => switch (outcome) {
    PluginConsentRecorded(:final answers) => !_holds(read, answers),
    PluginConsentNotRecorded(:final answers) ||
    PluginConsentChangedMeanwhile(:final answers) => _holds(read, answers),
    PluginConsentRefusal(:final refusal, :final answers) =>
      refusal.code == PluginRefusalCode.consentUngrantable &&
          answers.every(
            (answer) => _permissionIn(read, answer.slug)?.grantable ?? true,
          ),
    PluginConsentForbidden() || null => false,
  };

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
    emit(
      PluginConsentReady(
        surface: shown.surface,
        features: shown.features,
        writing: _writing,
        outcome: _outcome,
        answers: _answers,
      ),
    );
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

/// What one read answered.
typedef _Read = ({PluginConsentSurface surface, PluginUnitFeatures features});
