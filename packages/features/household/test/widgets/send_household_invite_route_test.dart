import 'dart:async';

import 'package:bge_test_support/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:household/household.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';
import 'package:user_search/user_search.dart';

import '../support/fake_household_invite_remote.dart';
import '../support/fake_user_remote.dart';

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

const _id = 'hh_1';

const _notAllowedOffCopy =
    "This household isn't taking invites from members right now. An owner or "
    'admin can still invite people.';
const _notFoundCopy = "We couldn't find this household";
const _loadingCopy = 'Loading the invite form\u{2026}';

Household _household({
  MemberInvitePolicy policy = MemberInvitePolicy.needsApproval,
}) => Household(
  id: _id,
  name: 'Den',
  settings: HouseholdSettings(memberInvitePolicy: policy),
  createdAt: DateTime.utc(2026, 10),
  updatedAt: DateTime.utc(2026, 10),
);

HouseholdMember _me(HouseholdRole role) => HouseholdMember(
  id: 'm_me',
  userId: 'u_me',
  householdId: _id,
  role: role,
  createdAt: DateTime.utc(2026, 10),
  updatedAt: DateTime.utc(2026, 10),
);

void main() {
  late _MockHouseholdRepository repository;
  late StreamController<List<HouseholdMember>> members;
  late StreamController<List<Household>> households;
  late StreamController<Hydration> status;
  late Household? household;
  late HouseholdMember? member;
  late Stream<Hydration>? hydration;
  late FakeSessionLease lease;
  late Future<void> Function()? onRefresh;

  setUp(() {
    onRefresh = null;
    repository = _MockHouseholdRepository();
    members = StreamController<List<HouseholdMember>>.broadcast();
    households = StreamController<List<Household>>.broadcast();
    status = StreamController<Hydration>.broadcast();
    household = null;
    member = null;
    hydration = status.stream;
    lease = FakeSessionLease();
    when(() => repository.getHousehold(_id)).thenAnswer((_) async => household);
    when(
      () => repository.getCurrentUserMember(_id),
    ).thenAnswer((_) async => member);
    when(() => repository.watchMembers(_id)).thenAnswer((_) => members.stream);
    when(() => repository.watchHouseholds())
        .thenAnswer((_) => households.stream);
  });

  tearDown(() {
    unawaited(members.close());
    unawaited(households.close());
    unawaited(status.close());
  });

  Widget harness() => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: const [
      ...HouseholdLocalizations.localizationsDelegates,
      UserSearchLocalizations.delegate,
    ],
    supportedLocales: HouseholdLocalizations.supportedLocales,
    home: SendHouseholdInviteRoute(
      householdId: _id,
      repository: repository,
      remote: FakeHouseholdInviteRemote(),
      users: FakeUserRemote(),
      session: lease,
      onSent: (_) {},
      onMemberSent: (_) {},
      hydration: hydration,
      onRefresh: onRefresh,
    ),
  );

  /// The cache has changed: what a hydrate's write looks like from here.
  Future<void> wrote(WidgetTester tester) async {
    members.add([?member]);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a cold cache spins until the roster lands, then offers the '
      'form to an owner (#572)', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(harness());
    status.add(const Hydration(state: HydrationState.running));
    await tester.pump();
    await tester.pump();

    expect(find.bySemanticsLabel(_loadingCopy), findsOneWidget);
    expect(find.byKey(SendHouseholdInviteScreen.notAllowedKey), findsNothing);
    expect(find.text(_notFoundCopy), findsNothing);

    household = _household();
    member = _me(HouseholdRole.householdOwner);
    await wrote(tester);

    expect(find.byKey(SendHouseholdInviteScreen.submitKey), findsOneWidget);
    expect(find.bySemanticsLabel(_loadingCopy), findsNothing);
    handle.dispose();
  });

  testWidgets('a member under policy Off sees the not-allowed text once the '
      'household is read', (tester) async {
    household = _household(policy: MemberInvitePolicy.off);
    member = _me(HouseholdRole.householdMember);
    hydration = null;

    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(SendHouseholdInviteScreen.notAllowedKey),
        matchRoot: true,
        matching: find.text(_notAllowedOffCopy),
      ),
      findsOneWidget,
    );
    expect(find.byKey(SendHouseholdInviteScreen.submitKey), findsNothing);
  });

  testWidgets('a failed hydrate on an absent household shows not-found, not '
      'the not-allowed text (#572)', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(harness());
    status.add(const Hydration(state: HydrationState.running));
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel(_loadingCopy), findsOneWidget);

    status.add(
      const Hydration(state: HydrationState.failed, lastPassFailed: true),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text(_notFoundCopy), findsOneWidget);
    expect(find.byKey(HouseholdDetailScreen.refreshBannerKey), findsOneWidget);
    expect(find.byKey(SendHouseholdInviteScreen.notAllowedKey), findsNothing);
    handle.dispose();
  });

  testWidgets('no hydration stream reads as settled: an absent household is '
      'not found (#572)', (tester) async {
    hydration = null;

    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump();

    expect(find.text(_notFoundCopy), findsOneWidget);
  });

  testWidgets("the not-found page's retry after a failed hydrate runs the "
      "households' pass, once at a time (#572)", (tester) async {
    final pass = Completer<void>();
    var passes = 0;
    onRefresh = () {
      passes++;
      return pass.future;
    };
    await tester.pumpWidget(harness());
    status.add(
      const Hydration(state: HydrationState.failed, lastPassFailed: true),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text(_notFoundCopy), findsOneWidget);

    await tester.tap(find.byKey(HouseholdDetailScreen.refreshRetryKey));
    await tester.pump();
    await tester.tap(
      find.byKey(HouseholdDetailScreen.refreshRetryKey),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(passes, 1);

    pass.complete();
    await tester.pump();
    await tester.tap(find.byKey(HouseholdDetailScreen.refreshRetryKey));
    await tester.pump();
    expect(passes, 2);
  });

  testWidgets('a role read that fails shows the form for a household the '
      'cache holds, not not-found (#572)', (tester) async {
    household = _household();
    when(
      () => repository.getCurrentUserMember(_id),
    ).thenAnswer((_) async => throw StateError('disposed'));
    await tester.pumpWidget(harness());
    status.add(
      const Hydration(state: HydrationState.refreshed, everRefreshed: true),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text(_notFoundCopy), findsNothing);
    expect(find.byType(SendHouseholdInviteScreen), findsOneWidget);
  });
}
