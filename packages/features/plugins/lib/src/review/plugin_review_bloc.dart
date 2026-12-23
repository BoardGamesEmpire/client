import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/review/plugin_review_event.dart';
import 'package:plugins/src/review/plugin_review_state.dart';

/// Shows what installing a posted plugin artifact means, and installs it
/// (#236).
///
/// The review is read by its checksum whenever the page opens, so a reload and
/// a shared link work. One thing goes at a time: another read, the advisory
/// check or the install.
///
/// ## A review on screen, read again
///
/// What stops an install can be put right elsewhere, such as the name of
/// another DataGateway, so a review can be read again. It stays on screen
/// meanwhile, and after a read that fails. A new one that asks for something
/// else says that something changed, since the install sends what the new one
/// shows, and the admin may have read only the old.
///
/// ## When the install is refused
///
/// A refusal that means the review is out of date, because a permission's risk
/// rose, someone else changed the plugin or the server dropped the language it
/// was read in, reads it again and says that something changed. The admin then
/// confirms what it asks for now. An install with no answer keeps the review,
/// since the server installs once however often it is asked.
class PluginReviewBloc extends Bloc<PluginReviewEvent, PluginReviewState> {
  PluginReviewBloc({
    required this._remote,
    required String sha256,
    BgeLogger? logger,
  }) : _sha256 = sha256.toLowerCase(),
       _logger = logger ?? BgeLogger('bge.plugins.review'),
       super(const PluginReviewLoading()) {
    on<PluginReviewLoadRequested>(_onLoadRequested, transformer: droppable());
    // These two and a read over a review hold each other off, which a
    // transformer of one's own can't, so each asks [PluginReviewReady.held].
    on<PluginReviewCheckRequested>(_onCheckRequested);
    on<PluginReviewInstallRequested>(_onInstallRequested);
    on<PluginReviewEdited>(_onEdited);
  }

  static final RegExp _checksum = RegExp(r'^[0-9a-f]{64}$');

  final PluginArtifactRemoteDataSource _remote;
  final String _sha256;
  final BgeLogger _logger;

  /// Whether the next review read replaces one the server called out of date.
  bool _outOfDate = false;

  Future<void> _onLoadRequested(
    PluginReviewLoadRequested event,
    Emitter<PluginReviewState> emit,
  ) async {
    final shown = state;
    if (shown is! PluginReviewReady) {
      emit(const PluginReviewLoading());
      return _read(emit);
    }
    if (shown.held) return;
    emit(
      PluginReviewReady(shown.review, activity: PluginReviewActivity.reading),
    );
    await _read(emit, over: shown);
  }

  /// Reads the review, with [over] on screen meanwhile when there is one.
  Future<void> _read(
    Emitter<PluginReviewState> emit, {
    PluginReviewReady? over,
  }) async {
    // An address nobody posted a plugin under.
    if (!_checksum.hasMatch(_sha256)) return emit(const PluginReviewGone());
    try {
      final review = await _remote.fetch(_sha256);
      final changed =
          _outOfDate ||
          (over != null &&
              (over.outcome is PluginReviewChanged ||
                  !_asksTheSame(over.review, review)));
      emit(
        PluginReviewReady(
          review,
          outcome: changed ? const PluginReviewChanged() : null,
        ),
      );
      _outOfDate = false;
    } on PluginRefusedException catch (error, stackTrace) {
      if (error.refusal.code == PluginRefusalCode.artifactNotFound) {
        return emit(const PluginReviewGone());
      }
      if (error.refusal.code == PluginRefusalCode.installAuthority) {
        return emit(const PluginReviewDenied());
      }
      _warn('Reading a plugin review was refused', error, stackTrace);
      emit(PluginReviewFailed(error.refusal));
    } on PluginForbiddenException {
      emit(const PluginReviewDenied());
    } on Object catch (error, stackTrace) {
      _warn('Reading a plugin review failed', error, stackTrace);
      emit(
        over == null
            ? const PluginReviewFailed()
            : PluginReviewReady(
                over.review,
                outcome: const PluginReviewReadFailed(),
              ),
      );
    }
  }

  Future<void> _onCheckRequested(
    PluginReviewCheckRequested event,
    Emitter<PluginReviewState> emit,
  ) async {
    final ready = state;
    if (ready is! PluginReviewReady || ready.held) return;
    final review = ready.review;
    emit(PluginReviewReady(review, activity: PluginReviewActivity.checking));

    PluginReviewReady settled(PluginReviewOutcome outcome) =>
        PluginReviewReady(review, outcome: outcome);
    try {
      final checked = await _remote.recheckAdvisories(_sha256);
      emit(
        PluginReviewReady(
          review.copyWith(advisoryCheck: checked.advisoryCheck),
        ),
      );
    } on PluginRefusedException catch (error, stackTrace) {
      if (error.refusal.code == PluginRefusalCode.artifactNotFound) {
        return emit(const PluginReviewGone());
      }
      if (error.refusal.code == PluginRefusalCode.installAuthority) {
        return emit(settled(const PluginReviewForbidden()));
      }
      _warn('Running the advisory check was refused', error, stackTrace);
      emit(settled(PluginReviewCheckRefused(error.refusal)));
    } on PluginForbiddenException {
      emit(settled(const PluginReviewForbidden()));
    } on Object catch (error, stackTrace) {
      _warn('Running the advisory check failed', error, stackTrace);
      emit(settled(const PluginReviewCheckFailed()));
    }
  }

  Future<void> _onInstallRequested(
    PluginReviewInstallRequested event,
    Emitter<PluginReviewState> emit,
  ) async {
    final ready = state;
    if (ready is! PluginReviewReady ||
        ready.held ||
        PluginInstallBlocker.of(ready.review).isNotEmpty) {
      return;
    }
    final review = ready.review;
    emit(PluginReviewReady(review, activity: PluginReviewActivity.installing));

    PluginReviewReady settled(PluginReviewOutcome outcome) =>
        PluginReviewReady(review, outcome: outcome);
    try {
      await _remote.install(_requestFor(review));
      emit(PluginReviewReady(review, activity: PluginReviewActivity.installed));
    } on PluginTransientException catch (error, stackTrace) {
      _warn('Installing a plugin was not answered', error, stackTrace);
      emit(settled(const PluginReviewUnanswered()));
    } on PluginRefusedException catch (error) {
      final refusal = error.refusal;
      if (refusal.code == PluginRefusalCode.artifactNotFound) {
        return emit(const PluginReviewGone());
      }
      if (!_meansOutOfDate(refusal.code)) {
        return emit(settled(PluginReviewRefused(refusal)));
      }
      _outOfDate = true;
      await _read(emit);
    } on PluginForbiddenException {
      emit(settled(const PluginReviewForbidden()));
    } on Object catch (error, stackTrace) {
      _warn('Installing a plugin failed', error, stackTrace);
      emit(settled(const PluginReviewInstallFailed()));
    }
  }

  void _onEdited(PluginReviewEdited event, Emitter<PluginReviewState> emit) {
    final ready = state;
    if (ready is! PluginReviewReady || ready.held || ready.outcome == null) {
      return;
    }
    emit(PluginReviewReady(ready.review));
  }

  /// The names are the review's own: the page lets nothing through until each
  /// has been retyped exactly.
  static PluginInstallRequest _requestFor(PluginArtifactReview review) =>
      PluginInstallRequest(
        sha256: review.sha256,
        locale: review.locale,
        shownRisks: [
          for (final permission in review.permissions)
            if (permission.consentScope == PluginConsentScope.server)
              PluginShownRisk(
                permissionSlug: permission.slug,
                riskLevel: permission.riskLevel,
              ),
        ],
        confirmCriticalSlugs: review.criticalSlugsToReenter,
        acknowledgeForbiddenImports: review.forbiddenImportsToAccept,
        acknowledgeAdvisoryPackages: review.advisoryCheck.packagesToReenter,
        confirmAdvisorySkip: review.advisoryCheck.skipConfirmationRequired,
      );

  /// Whether [after] says what [before] did, apart from what stops the install,
  /// which the page shows by offering Install or not, and from dates that move
  /// on by themselves.
  static bool _asksTheSame(
    PluginArtifactReview before,
    PluginArtifactReview after,
  ) =>
      after ==
      before.copyWith(
        installState: after.installState,
        installedVersion: after.installedVersion,
        dataGatewayNameConflict: after.dataGatewayNameConflict,
        expiresAt: after.expiresAt,
        advisoryCheck: before.advisoryCheck.copyWith(
          checkedAt: after.advisoryCheck.checkedAt,
        ),
      );

  static bool _meansOutOfDate(PluginRefusalCode code) => switch (code) {
    PluginRefusalCode.consentStale ||
    PluginRefusalCode.consentLocale ||
    PluginRefusalCode.advisoryConfirmation ||
    PluginRefusalCode.criticalConfirmation ||
    PluginRefusalCode.staticAnalysis ||
    PluginRefusalCode.installConflict ||
    PluginRefusalCode.reinstallConflict ||
    PluginRefusalCode.dataGatewayNameConflict => true,
    _ => false,
  };

  void _warn(String message, Object error, StackTrace stackTrace) =>
      _logger.warn(message, error: error, stackTrace: stackTrace);
}
