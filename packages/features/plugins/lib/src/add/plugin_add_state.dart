import 'package:equatable/equatable.dart';
import 'package:network_interface/network_interface.dart';

/// The file chosen on the Add plugin page, as the page shows it.
final class PluginAddFile extends Equatable {
  const PluginAddFile({required this.name, required this.length});

  final String name;
  final int length;

  @override
  List<Object?> get props => [name, length];
}

/// Why the file the user picked last was not taken. An earlier choice stays.
sealed class PluginAddFileProblem extends Equatable {
  const PluginAddFileProblem();

  @override
  List<Object?> get props => const [];
}

/// It is [length] bytes, over the server's limit.
final class PluginAddFileTooLarge extends PluginAddFileProblem {
  const PluginAddFileTooLarge(this.length);

  final int length;

  @override
  List<Object?> get props => [length];
}

/// The platform couldn't hand it over.
final class PluginAddFileUnreadable extends PluginAddFileProblem {
  const PluginAddFileUnreadable();
}

/// Why a post did not go through.
sealed class PluginAddFailure {
  const PluginAddFailure();
}

/// The server refused it and said why.
final class PluginAddRefused extends PluginAddFailure {
  const PluginAddRefused(this.refusal);

  final PluginRefusal refusal;
}

/// The caller may not add plugins.
final class PluginAddForbidden extends PluginAddFailure {
  const PluginAddForbidden();
}

/// The chosen file couldn't be read as it was sent.
final class PluginAddUnreadable extends PluginAddFailure {
  const PluginAddUnreadable();
}

/// Anything else that sending again won't change.
final class PluginAddFailed extends PluginAddFailure {
  const PluginAddFailed();
}

/// Where the Add plugin page stands (#236). Every state carries the chosen
/// [file] and what was wrong with the last pick.
sealed class PluginAddState extends Equatable {
  const PluginAddState({this.file, this.fileProblem});

  final PluginAddFile? file;
  final PluginAddFileProblem? fileProblem;

  /// This state with another file choice.
  PluginAddState withChoice({
    required PluginAddFile? file,
    required PluginAddFileProblem? fileProblem,
  });

  @override
  List<Object?> get props => [file, fileProblem];
}

/// The form, with why the last post failed.
final class PluginAddEditing extends PluginAddState {
  const PluginAddEditing({this.failure, super.file, super.fileProblem});

  final PluginAddFailure? failure;

  @override
  PluginAddEditing withChoice({
    required PluginAddFile? file,
    required PluginAddFileProblem? fileProblem,
  }) => PluginAddEditing(
    failure: failure,
    file: file,
    fileProblem: fileProblem,
  );

  @override
  List<Object?> get props => [...super.props, failure];
}

/// A post is on its way.
final class PluginAddSending extends PluginAddState {
  const PluginAddSending({
    required this.upload,
    this.progress,
    super.file,
    super.fileProblem,
  });

  /// Whether a file is being sent, rather than a link.
  final bool upload;

  /// How much of an upload has gone, from 0 to 1 in whole percents, and 1 only
  /// once the last byte has. Null when it can't be measured, and for a link.
  final double? progress;

  @override
  PluginAddSending withChoice({
    required PluginAddFile? file,
    required PluginAddFileProblem? fileProblem,
  }) => PluginAddSending(
    upload: upload,
    progress: progress,
    file: file,
    fileProblem: fileProblem,
  );

  @override
  List<Object?> get props => [...super.props, upload, progress];
}

/// What the user's last look for a post with no answer came to.
enum PluginAddLook {
  /// The user hasn't asked.
  none,

  /// The server doesn't have it yet.
  notThere,

  /// The server didn't answer this either.
  noAnswer,
}

/// The server never answered a post, which it may still be working on.
final class PluginAddUnanswered extends PluginAddState {
  const PluginAddUnanswered({
    required this.sha256,
    required this.checking,
    this.lastLook = PluginAddLook.none,
    this.looks = 0,
    super.file,
    super.fileProblem,
  });

  final String sha256;

  /// Whether the server is being asked for it now.
  final bool checking;

  /// What the user's last look came to. It stays while the next is under way.
  final PluginAddLook lastLook;

  /// How many looks the user asked for have ended, so that one that ends as
  /// the last did is told apart from it, and announced again.
  final int looks;

  @override
  PluginAddUnanswered withChoice({
    required PluginAddFile? file,
    required PluginAddFileProblem? fileProblem,
  }) => PluginAddUnanswered(
    sha256: sha256,
    checking: checking,
    lastLook: lastLook,
    looks: looks,
    file: file,
    fileProblem: fileProblem,
  );

  @override
  List<Object?> get props => [
    ...super.props,
    sha256,
    checking,
    lastLook,
    looks,
  ];
}

/// The server has the plugin artifact, and it can be reviewed.
final class PluginAddPosted extends PluginAddState {
  const PluginAddPosted(this.sha256, {super.file, super.fileProblem});

  final String sha256;

  @override
  PluginAddPosted withChoice({
    required PluginAddFile? file,
    required PluginAddFileProblem? fileProblem,
  }) => PluginAddPosted(sha256, file: file, fileProblem: fileProblem);

  @override
  List<Object?> get props => [...super.props, sha256];
}
