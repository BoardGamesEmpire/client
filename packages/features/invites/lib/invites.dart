/// Invites (#511): the invite inbox, where the user answers the invites sent
/// to them, to a household or to an event; the sent invites, where they
/// withdraw the ones they sent, of either kind; and what other screens share
/// with those: the paging and row helpers every invite list uses, the
/// household's own list among them, and the sending of an answer (#1229).
///
/// One of the three feature packages another feature may depend on, with
/// `game_filters` and `user_search`. It never imports another feature, and
/// touches neither routing nor DI: opening what an accept joined is a
/// callback the shell passes in. It exports its localizations because the
/// rows other packages draw word their expiry with them, and `app_shell`
/// registers the delegate.
library;

export 'l10n/invites_localizations.dart';

export 'src/bloc/invite_inbox_bloc.dart';
export 'src/bloc/invite_inbox_event.dart';
export 'src/bloc/invite_inbox_state.dart';
export 'src/bloc/invite_pages.dart';
export 'src/bloc/sent_invites_bloc.dart';
export 'src/bloc/sent_invites_event.dart';
export 'src/bloc/sent_invites_state.dart';
export 'src/invite_answer.dart';
export 'src/invite_answer_message.dart';
export 'src/invite_answer_outcome.dart';
export 'src/invite_context_name.dart';
export 'src/invite_role_label.dart';
export 'src/invite_withdraw_message.dart';
export 'src/invites/invite_expiry_line.dart';
export 'src/invites/sent_invite_filter.dart';
export 'src/screens/invite_inbox_screen.dart';
export 'src/screens/sent_invites_screen.dart';
export 'src/send_invite_answer.dart';
export 'src/sent_invite_actions.dart';
export 'src/widgets/confirm_invite_decline.dart';
export 'src/widgets/invite_awaiting_badge.dart';
export 'src/widgets/invite_busy_indicator.dart';
