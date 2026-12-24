import 'package:equatable/equatable.dart';

/// How the imports of a `GameImportGroup` stand (#1047), counted in the
/// games asked for.
final class GameImportGroupState extends Equatable {
  const GameImportGroupState({
    required this.total,
    this.done = 0,
    this.imported = 0,
    this.incomplete = 0,
    this.retryable = 0,
    this.stillRunning = 0,
    this.resendsAll = false,
    this.tooManyMax,
  });

  /// How many games there are.
  final int total;

  /// How many imports are done: not under way.
  final int done;

  /// How many of those [done] left their game on the server.
  final int imported;

  /// How many of those [imported] left it there without everything else in
  /// its import: another game of it failed or was cancelled, or was still
  /// running as the polls ran out.
  final int incomplete;

  /// Games the footer's Try again would send. 0 while any import runs.
  final int retryable;

  /// Games the footer's Check again would poll. 0 while any import runs.
  final int stillRunning;

  /// Whether a start of several games got no answer, so only all of them can
  /// be sent again.
  final bool resendsAll;

  /// The most games the server takes, once it has refused the start for more.
  final int? tooManyMax;

  @override
  List<Object?> get props => [
    total,
    done,
    imported,
    incomplete,
    retryable,
    stillRunning,
    resendsAll,
    tooManyMax,
  ];
}
