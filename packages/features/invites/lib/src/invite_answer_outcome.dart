import 'package:equatable/equatable.dart';
import 'package:invites/l10n/invites_localizations.dart';
import 'package:invites/src/invite_answer.dart';
import 'package:invites/src/invite_answer_message.dart';
import 'package:invites/src/invite_context_name.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

/// How an answer to an invite went, for whichever screen reports it (#511,
/// #1229).
final class InviteAnswerOutcome extends Equatable {
  const InviteAnswerOutcome({
    required this.action,
    required this.result,
    required this.context,
    this.accepted,
    this.error,
  });

  final InviteAnswer action;
  final InviteAnswerResult result;

  /// What the invite was to, as its row named it.
  final InviteContext context;

  /// The household joined or the event now attended. Set only after an
  /// accept that was done.
  final InviteAcceptance? accepted;

  /// What the answer failed with, for `inviteAnswerMessage`.
  final Object? error;

  @override
  List<Object?> get props => [action, result, context, accepted, error];
}

/// The words for [outcome]: what was joined or declined, or why not. [inList]
/// is [inviteAnswerMessage]'s.
String inviteAnswerOutcomeMessage(
  InvitesLocalizations l10n,
  InviteAnswerOutcome outcome, {
  bool inList = true,
}) {
  switch (outcome.result) {
    case InviteAnswerResult.done:
      final name = inviteContextName(l10n, outcome.context);
      return switch (outcome.accepted) {
        JoinedHousehold() => l10n.inviteInboxJoined(name),
        JoinedEvent() => l10n.inviteInboxAttending(name),
        // A decline: an accept that was done always says what it joined.
        null => l10n.inviteInboxDeclined,
      };
    case InviteAnswerResult.refused || InviteAnswerResult.failed:
      return inviteAnswerMessage(
        l10n,
        outcome.action,
        outcome.error ?? outcome,
        context: outcome.context,
        inList: inList,
      );
  }
}

/// The tone of the banner that reports an answer ending in [result].
BgeBannerTone inviteAnswerOutcomeTone(InviteAnswerResult result) =>
    switch (result) {
      InviteAnswerResult.done => BgeBannerTone.success,
      InviteAnswerResult.refused => BgeBannerTone.warning,
      InviteAnswerResult.failed => BgeBannerTone.error,
    };
