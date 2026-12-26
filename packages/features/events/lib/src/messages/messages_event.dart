import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Input to the list of the user's event chats (#1441).
sealed class MessagesEvent extends Equatable {
  const MessagesEvent();

  @override
  List<Object?> get props => [];
}

/// Read page 1 from nothing: what the list shows when it opens, and what Try
/// again asks for after a failed load.
final class MessagesLoadRequested extends MessagesEvent {
  const MessagesLoadRequested();
}

/// Read again the rows asked for so far, and show them in place of every row
/// held. The rows stay while it runs, and stay when it fails.
final class MessagesRefreshRequested extends MessagesEvent {
  const MessagesRefreshRequested();
}

/// Read the next page, and add it below.
final class MessagesMoreRequested extends MessagesEvent {
  const MessagesMoreRequested();
}

/// List the chats of archived events too, or leave them out.
final class MessagesArchivedChanged extends MessagesEvent {
  const MessagesArchivedChanged({required this.include});

  final bool include;

  @override
  List<Object?> get props => [include];
}

// How the bloc's own subscription reaches its handler.

/// A standing was saved, as the chat's own page saves one (#1439).
final class MessagesStandingHeard extends MessagesEvent {
  const MessagesStandingHeard(this.eventId, this.standing);

  final String eventId;
  final ChatStanding standing;

  @override
  List<Object?> get props => [eventId, standing];
}
