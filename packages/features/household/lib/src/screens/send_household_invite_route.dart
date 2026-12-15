import 'package:flutter/material.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:household/src/reads/household_viewer_read.dart';
import 'package:household/src/screens/send_household_invite_screen.dart';
import 'package:household/src/widgets/household_message_pages.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Resolves who is looking and the household's member invite policy, then
/// shows the send-invite form (#455, #569).
///
/// Both are cache reads, made through `watchHouseholdViewer`, which waits on
/// the household hydrate as the detail screen does (#572). Until the cache
/// has answered, or while the household is missing and the hydrate might
/// still fill it, the page shows a spinner under the form's own title, so
/// the route does not flash a different screen first. A household that is
/// still missing once the hydrate has settled is not found, with the
/// may-be-stale banner and its retry when the hydrate failed. Not "only
/// owners and admins can invite": that is said of a household the cache
/// holds, to a viewer the cache places or cannot place, by the form itself.
///
/// Asked again whenever the household's roster or the households change, or
/// the hydrate reports: on a deep link the cache may be cold when the route
/// opens, and the hydrate's rows are what let the form open. A role or a
/// policy changed under the open form reaches it the same way, so a switch to
/// `Off` replaces a member's form with the reason. A failed read leaves the
/// last answer standing.
///
/// Give it a key of the household's id: a new household is a new read of who
/// is looking, and without the key a `go` between two households' forms
/// would offer the first one's roles until the second read lands.
class SendHouseholdInviteRoute extends StatelessWidget {
  const SendHouseholdInviteRoute({
    required this.householdId,
    required this.repository,
    required this.remote,
    required this.users,
    required this.session,
    required this.onSent,
    required this.onMemberSent,
    this.hydration,
    this.onBackToHouseholds,
    this.onRefresh,
    super.key,
  });

  final String householdId;
  final HouseholdRepository repository;
  final HouseholdInviteRemoteDataSource remote;
  final UserRemoteDataSource users;

  /// The user session [repository] and [remote] came from, for the form's
  /// late outcome (#694).
  final SessionLease session;

  /// Called once an owner's or admin's invite is sent, with the form's
  /// context.
  final void Function(BuildContext context) onSent;

  /// Called in place of [onSent] once a member's invite is sent (#569).
  final void Function(BuildContext context) onMemberSent;

  /// What the households' hydrate is doing, which the household not being in
  /// the cache waits on (#572). Null where this composition has no hydrate,
  /// which reads as settled, so the route does not spin forever.
  final Stream<Hydration>? hydration;

  /// The not-found page's Back to households (#572). The household screen
  /// beneath reads the same cache and would only show that page again, and
  /// the form can sit under settings or the household's invites too, so the
  /// caller takes all of them away. Null pops this page only.
  final void Function(BuildContext context)? onBackToHouseholds;

  /// Runs the households' own pass after a send refused with 403, and from
  /// the not-found page's retry after a failed pass.
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) => _SendHouseholdInviteReads(
    // A new household is a new read.
    key: ValueKey<String>(householdId),
    route: this,
  );
}

class _SendHouseholdInviteReads extends StatefulWidget {
  const _SendHouseholdInviteReads({required this.route, super.key});

  final SendHouseholdInviteRoute route;

  @override
  State<_SendHouseholdInviteReads> createState() =>
      _SendHouseholdInviteReadsState();
}

class _SendHouseholdInviteReadsState extends State<_SendHouseholdInviteReads> {
  late final Stream<HouseholdViewerRead> _reads;

  @override
  void initState() {
    super.initState();
    final route = widget.route;
    _reads = watchHouseholdViewer(
      repository: route.repository,
      householdId: route.householdId,
      hydration: route.hydration,
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    return StreamBuilder<HouseholdViewerRead>(
      stream: _reads,
      builder: (context, snapshot) {
        final read = snapshot.data ?? const HouseholdViewerWaiting();
        return switch (read) {
          HouseholdViewerWaiting() => BgePage(
            title: Text(HouseholdLocalizations.of(context).inviteSendTitle),
            width: BgePageWidth.pane,
            centerVertically: true,
            child: Center(
              child: BgeLoadingState(
                label: HouseholdLocalizations.of(context).inviteSendLoading,
              ),
            ),
          ),
          HouseholdViewerAbsent(:final refreshFailed) => HouseholdNotFoundPage(
            refreshFailed: refreshFailed,
            onRetry: route.onRefresh,
            onBack:
                route.onBackToHouseholds ??
                (context) => Navigator.of(context).maybePop(),
          ),
          HouseholdViewerFound(:final household, :final role) =>
            SendHouseholdInviteScreen(
              householdId: route.householdId,
              viewerRole: role,
              memberInvitePolicy: household.settings?.memberInvitePolicy,
              remote: route.remote,
              users: route.users,
              session: route.session,
              onRefresh: route.onRefresh,
              onSent: route.onSent,
              onMemberSent: route.onMemberSent,
            ),
        };
      },
    );
  }
}
