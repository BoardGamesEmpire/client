import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/plugins.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/add/plugin_add_event.dart';
import 'package:plugins/src/add/plugin_add_state.dart';

/// Gives the server a plugin artifact, by link or from a file (#236).
///
/// ## The chosen file
///
/// The bloc owns it, and releases it once: when another takes its place, or
/// when the bloc closes. A file a post is reading is released only once that
/// post has settled, so closing stops the post first. A file that is too
/// large, or that arrives after the bloc closed, is released at once.
///
/// Each press opens a pick, even with one open: in a browser that doesn't say
/// when its file dialog is closed, the first never answers, and only another
/// can end the wait. The phones refuse a second instead, so a pick that fails
/// while another is open is not worth saying.
///
/// ## A post with no answer
///
/// The server can take minutes to download and check a plugin artifact, and
/// goes on after a connection drops. So a post that ends without an answer is
/// looked up by its checksum, once here and again whenever the user asks.
/// Sending it again is safe too: the server keeps one of each.
class PluginAddBloc extends Bloc<PluginAddEvent, PluginAddState> {
  PluginAddBloc({
    required this._remote,
    this._picker,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.plugins.add'),
       super(const PluginAddEditing()) {
    on<PluginAddFileRequested>(_onFileRequested);
    on<PluginAddSubmitted>(_onSubmitted);
    on<PluginAddCancelled>((_, _) => _stopPost());
    on<PluginAddCheckRequested>(_onCheckRequested);
    on<PluginAddEdited>(_onEdited);
  }

  final PluginArtifactRemoteDataSource _remote;
  final PluginArtifactPicker? _picker;
  final BgeLogger _logger;

  PickedPluginArtifact? _file;

  /// The picks that have not answered.
  int _openPicks = 0;

  /// Completes to stop the post under way, if there is one.
  Completer<void>? _cancel;

  /// Settles, never with an error, once the last post no longer reads a file.
  Future<void> _postSettled = Future.value();

  /// Whether a post, or the look for one that was not answered, is under way
  /// or has come through.
  bool get _held => switch (state) {
    PluginAddSending() || PluginAddPosted() => true,
    PluginAddUnanswered(:final checking) => checking,
    PluginAddEditing() => false,
  };

  Future<void> _onFileRequested(
    PluginAddFileRequested event,
    Emitter<PluginAddState> emit,
  ) async {
    final picker = _picker;
    if (picker == null || _held) return;

    final PickedPluginArtifact? file;
    _openPicks++;
    try {
      file = await picker.pick();
      _openPicks--;
    } on Object catch (error, stackTrace) {
      _openPicks--;
      _logger.warn(
        'Choosing a plugin artifact failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_openPicks > 0) return;
      return emit(
        state.withChoice(
          file: state.file,
          fileProblem: const PluginAddFileUnreadable(),
        ),
      );
    }
    if (file == null) return;
    if (isClosed) return _release(file);

    if (file.length > PluginArtifactRemoteDataSource.maxArtifactBytes) {
      unawaited(_release(file));
      return emit(
        state.withChoice(
          file: state.file,
          fileProblem: PluginAddFileTooLarge(file.length),
        ),
      );
    }

    if (_file case final replaced?) {
      unawaited(_postSettled.then((_) => _release(replaced)));
    }
    _file = file;
    final chosen = PluginAddFile(name: file.name, length: file.length);
    emit(
      _held
          ? state.withChoice(file: chosen, fileProblem: null)
          // Whatever the last post came to was about another file.
          : PluginAddEditing(file: chosen),
    );
  }

  Future<void> _onSubmitted(
    PluginAddSubmitted event,
    Emitter<PluginAddState> emit,
  ) async {
    if (_held) return;
    final url = event.url;
    final file = _file;
    final PluginArtifactSource source;
    if (url != null) {
      source = PluginArtifactLink(url);
    } else if (file != null) {
      source = PluginArtifactUpload(file);
    } else {
      return;
    }

    final cancel = _cancel = Completer<void>();
    final settled = Completer<void>();
    _postSettled = settled.future;
    var live = true;
    emit(
      PluginAddSending(
        upload: url == null,
        progress: url == null ? 0 : null,
        file: state.file,
      ),
    );

    try {
      await _remote.post(
        source,
        sha256: event.sha256,
        cancelled: cancel.future,
        onSendProgress: url != null
            ? null
            : (sent, total) {
                if (!live || emit.isDone) return;
                emit(
                  PluginAddSending(
                    upload: true,
                    progress: _progress(sent, total),
                    file: state.file,
                    fileProblem: state.fileProblem,
                  ),
                );
              },
      );
      emit(_posted(event.sha256));
    } on PluginPostCancelledException {
      emit(_editing());
    } on PluginTransientException catch (error, stackTrace) {
      _logger.warn(
        'Posting a plugin artifact was not answered',
        error: error,
        stackTrace: stackTrace,
      );
      // The file is no longer read, whatever the look comes to.
      settled.complete();
      if (isClosed) return;
      if (cancel.isCompleted) return emit(_editing());
      await _lookFor(event.sha256, emit);
    } on Object catch (error, stackTrace) {
      emit(_editing(_failureFor(error, stackTrace)));
    } finally {
      live = false;
      if (!settled.isCompleted) settled.complete();
      if (identical(_cancel, cancel)) _cancel = null;
    }
  }

  Future<void> _onCheckRequested(
    PluginAddCheckRequested event,
    Emitter<PluginAddState> emit,
  ) async {
    final unanswered = state;
    if (unanswered is! PluginAddUnanswered || unanswered.checking) return;
    await _lookFor(unanswered.sha256, emit, asked: unanswered);
  }

  /// Reads the plugin artifact back by its checksum. [asked] is where the page
  /// stood when it was the user who asked, and what this comes to is then
  /// worth saying. Until it has, the page says what it did.
  Future<void> _lookFor(
    String sha256,
    Emitter<PluginAddState> emit, {
    PluginAddUnanswered? asked,
  }) async {
    final lastLook = asked?.lastLook ?? PluginAddLook.none;
    final looks = asked?.looks ?? 0;
    PluginAddUnanswered unanswered({
      required bool checking,
      required PluginAddLook lastLook,
      required int looks,
    }) => PluginAddUnanswered(
      sha256: sha256,
      checking: checking,
      lastLook: lastLook,
      looks: looks,
      file: state.file,
      fileProblem: state.fileProblem,
    );
    PluginAddUnanswered ended(PluginAddLook look) => unanswered(
      checking: false,
      lastLook: asked == null ? lastLook : look,
      looks: asked == null ? looks : looks + 1,
    );

    emit(unanswered(checking: true, lastLook: lastLook, looks: looks));
    try {
      await _remote.fetch(sha256);
      emit(_posted(sha256));
    } on PluginRefusedException catch (error, stackTrace) {
      emit(
        error.refusal.code == PluginRefusalCode.artifactNotFound
            ? ended(PluginAddLook.notThere)
            : _editing(_failureFor(error, stackTrace)),
      );
    } on PluginTransientException catch (error, stackTrace) {
      _logger.warn(
        'Looking for a posted plugin artifact was not answered',
        error: error,
        stackTrace: stackTrace,
      );
      emit(ended(PluginAddLook.noAnswer));
    } on Object catch (error, stackTrace) {
      emit(_editing(_failureFor(error, stackTrace)));
    }
  }

  void _onEdited(PluginAddEdited event, Emitter<PluginAddState> emit) {
    if (_held) return;
    emit(_editing());
  }

  PluginAddEditing _editing([PluginAddFailure? failure]) => PluginAddEditing(
    failure: failure,
    file: state.file,
    fileProblem: state.fileProblem,
  );

  PluginAddPosted _posted(String sha256) => PluginAddPosted(
    sha256,
    file: state.file,
    fileProblem: state.fileProblem,
  );

  PluginAddFailure _failureFor(Object error, StackTrace stackTrace) {
    switch (error) {
      case PluginRefusedException(:final refusal):
        return PluginAddRefused(refusal);
      case PluginForbiddenException():
        return const PluginAddForbidden();
      case PluginArtifactUnreadableException():
        _logger.warn(
          'The chosen plugin artifact could not be read',
          error: error,
          stackTrace: stackTrace,
        );
        return const PluginAddUnreadable();
      default:
        _logger.warn(
          'Posting a plugin artifact failed',
          error: error,
          stackTrace: stackTrace,
        );
        return const PluginAddFailed();
    }
  }

  /// [sent] of [total] in whole percents, 1 only once everything has gone.
  static double? _progress(int sent, int total) {
    if (total <= 0) return null;
    if (sent >= total) return 1;
    return (sent * 100 ~/ total) / 100;
  }

  void _stopPost() {
    final cancel = _cancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  Future<void> _release(PickedPluginArtifact file) async {
    try {
      await file.release();
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Releasing a chosen plugin artifact failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> close() {
    _stopPost();
    if (_file case final file?) {
      _file = null;
      unawaited(_postSettled.then((_) => _release(file)));
    }
    // Not awaited first, so that the bloc reads as closed from the turn this
    // starts in, and a pick that lands from then on is let go.
    return super.close();
  }
}
