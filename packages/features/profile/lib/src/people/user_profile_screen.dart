import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/l10n/profile_localizations.dart';
import 'package:profile/src/form/profile_reach.dart';
import 'package:profile/src/people/profile_section.dart';
import 'package:profile/src/people/user_profile_cubit.dart';
import 'package:profile/src/people/user_profile_details.dart';
import 'package:profile/src/people/user_profile_state.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A person's profile (#540): their avatar and name, their bio, and how they
/// play, as far as they have shared it with the viewer. With
/// [UserProfileScreen.own] it is the user's own (#1477).
///
/// The page is the viewer's read of one person, held in memory: nothing is
/// stored, and it is read again each time the page opens.
///
/// ## The header
///
/// The name is the profile's, or, until it arrives or where there is none to
/// read, the [seed]'s: what the row that opened the page already knew. With
/// neither, the page says "This person", or "Your profile" on the user's own.
/// The avatar follows the same order.
///
/// A closed profile has only the username the server sends. Nothing of the
/// seed shows beside it: the owner chose not to share that here (#1507).
///
/// ## States
///
/// Loading, with the header from the seed. The profile, with the bio and the
/// details. Closed: the profile isn't open to the viewer. Unavailable: the
/// server has no profile to answer with. Both are answers and not errors, and
/// say so under the header. Failed: the shared error state, with a retry, in
/// place of the profile part only.
///
/// ## Your own
///
/// It has *Edit* under the header in every state, and says how the profile is
/// set, not who can see it: the server decides that for each viewer. A
/// profile the server doesn't have yet is one still being set up, with Try
/// again.
///
/// It is read again as whatever covered the page leaves, so an edit shows
/// (#1477). The user can be back before the server has taken the edit, so it
/// is read again as [edited] says a save has ended too. The profile stays on
/// screen meanwhile. If a read fails it still stays, under a banner that says
/// it may be out of date and tries again.
///
/// ## The sections
///
/// [sections] draw under the profile part, in the order given, in every
/// state, loading, unavailable and failed too: they read for themselves, so a
/// person whose profile isn't available can still be added as a friend. They
/// are given the seed, or, with none, one made of the user id and, once the
/// profile has shown, its names. One that draws nothing takes no room.
///
/// A closed profile keeps only the sections that don't close with it, which
/// are given the id and the username. The others draw until the server has
/// answered, then go (#1507). An open one can still keep things from the
/// viewer, so [accessChanged] is for a section that learns they may now see
/// more: a closed profile is read again, and the sections that close with it
/// start afresh, whatever the page shows by then. If that read fails, the
/// closed page stays under the banner that tries again.
/// [accessMayHaveChanged] is for one that can't tell whether they may: only a
/// closed profile is read again.
///
/// ## Keeping keyboard focus
///
/// Try again goes as the read starts, and would take focus with it, so focus
/// goes to the page's name, which is no Tab stop but is always there. The
/// same goes for the read as the user's own page is uncovered over a failure.
/// The banner's keeps its place while the read runs, and hands focus to the
/// name if it had it when the banner goes. So does a section a closed profile
/// leaves off, and one that starts afresh. Any of them can go while another
/// page covers this one, which keeps focus: the name has it on the way back.
class UserProfileScreen extends StatelessWidget {
  /// Another person's profile.
  const UserProfileScreen({
    required this.remote,
    required this.userId,
    required this.onOpenLink,
    this.seed,
    this.sections = const [],
    super.key,
  }) : own = false,
       onEdit = null,
       edited = null;

  /// The user's own profile, which [userId] names to the sections.
  const UserProfileScreen.own({
    required this.remote,
    required this.userId,
    required this.onOpenLink,
    required this.onEdit,
    this.edited,
    this.seed,
    this.sections = const [],
    super.key,
  }) : own = true;

  /// Key on the header: the avatar, the name and the lines under it.
  static const Key headerKey = Key('user_profile.header');

  /// Key on *Edit*, on the user's own page.
  static const Key editKey = Key('user_profile.edit');

  /// Key on the retry of the banner that says the page may be out of date.
  static const Key refreshKey = Key('user_profile.refresh');

  /// Key on the line that says how the user's own profile is set.
  static const Key reachKey = Key('user_profile.reach');

  /// Key on the bio.
  static const Key bioKey = Key('user_profile.bio');

  /// Key on the details.
  static const Key detailsKey = Key('user_profile.details');

  /// Key on the loading indicator.
  static const Key loadingKey = Key('user_profile.loading');

  /// Key on the error state.
  static const Key errorKey = Key('user_profile.error');

  /// Key on the line that says the profile is closed to the viewer.
  static const Key closedKey = Key('user_profile.closed');

  /// Key on the line that says there is no profile to show.
  static const Key unavailableKey = Key('user_profile.unavailable');

  /// Key on the state of a user whose own profile isn't there yet.
  static const Key notReadyKey = Key('user_profile.not_ready');

  /// Reads again what the server may now answer differently, as when the
  /// viewer and the person have just become friends (#1507): the profile where
  /// it is closed, and the sections that close with it. [context] is one a
  /// section is built with.
  static void accessChanged(BuildContext context) =>
      context.findAncestorStateOfType<_ViewState>()?._accessChanged();

  /// Reads the profile again where it is closed, and nothing else: for a
  /// section that finds the viewer and the person friends, and can't tell
  /// whether they were as the page was read (#1507). [context] is as for
  /// [accessChanged].
  static void accessMayHaveChanged(BuildContext context) =>
      context.findAncestorStateOfType<_ViewState>()?._readAgainIfClosed();

  final UserProfileRemoteDataSource remote;
  final String userId;

  /// What the opener knew of the person, or null for a restored page, a link
  /// or a notification.
  final UserProfileSeed? seed;

  /// Opens a link in the bio.
  final void Function(Uri uri) onOpenLink;

  /// What draws under the profile part. The ids are unique.
  final List<ProfileSection> sections;

  /// Whether this is the user's own page, as [UserProfileScreen.own] makes it.
  final bool own;

  /// Opens the form that edits the profile. Null offers no *Edit*: on another
  /// person's page, and on the user's own while there is no form to open.
  final VoidCallback? onEdit;

  /// Says that a save of the user's own profile has ended, on the form.
  final Stream<void>? edited;

  @override
  Widget build(BuildContext context) => BlocProvider<UserProfileCubit>(
    // Another person, another server's read, or the user's own page in place
    // of the one others see, is another page.
    key: ValueKey<(UserProfileRemoteDataSource, String, bool)>((
      remote,
      userId,
      own,
    )),
    create: (_) {
      final cubit = UserProfileCubit(
        read: own
            ? () async => OpenProfile(await remote.fetchOwn())
            : () => remote.fetchById(userId),
      );
      unawaited(cubit.load());
      return cubit;
    },
    child: _View(
      userId: userId,
      seed: seed,
      onOpenLink: onOpenLink,
      sections: sections,
      own: own,
      onEdit: onEdit,
      edited: edited,
    ),
  );
}

class _View extends StatefulWidget {
  const _View({
    required this.userId,
    required this.seed,
    required this.onOpenLink,
    required this.sections,
    required this.own,
    required this.onEdit,
    required this.edited,
  });

  final String userId;
  final UserProfileSeed? seed;
  final void Function(Uri uri) onOpenLink;
  final List<ProfileSection> sections;
  final bool own;
  final VoidCallback? onEdit;
  final Stream<void>? edited;

  @override
  State<_View> createState() => _ViewState();
}

/// The banner, where `section` is null, or a section that closes with the
/// profile, as it was made at `access`.
typedef _Part = ({String? section, int access});

class _ViewState extends State<_View> {
  /// On the page's name, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _name = FocusNode(
    debugLabel: 'user profile name',
    skipTraversal: true,
  );

  /// Round the banner: it says whether focus is inside it, and takes none
  /// itself.
  final FocusNode _bannerArea = FocusNode(
    debugLabel: 'user profile banner',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Round what stands in for a profile that couldn't be read, or isn't there
  /// yet, as [_bannerArea] is round the banner.
  final FocusNode _failureArea = FocusNode(
    debugLabel: 'user profile failure',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Round each section, by its id: it says whether focus is inside, and
  /// takes none itself.
  final BgeFocusNodeRegistry<String> _sections = BgeFocusNodeRegistry(
    debugLabel: 'user profile section',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Counts the calls to [_accessChanged]. The sections that close with the
  /// profile are keyed by it, so each call makes them afresh.
  int _access = 0;

  /// On the part of the page that a covering page left with its focus, which
  /// can go before the page is back.
  late final BgeOpenedRowWatch<_Part> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (part) =>
        _stands(part) ? BgeRowStanding.listed : BgeRowStanding.gone,
    target: (_) => _name,
    focusedRow: _rememberedPart,
  );

  /// Hears [UserProfileScreen.edited], from [initState] until [dispose].
  StreamSubscription<void>? _edited;

  @override
  void initState() {
    super.initState();
    _edited = widget.edited?.listen(_onEdited);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void didUpdateWidget(_View oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.edited != oldWidget.edited) {
      unawaited(_edited?.cancel());
      _edited = widget.edited?.listen(_onEdited);
    }
  }

  @override
  void dispose() {
    unawaited(_edited?.cancel());
    _watch.dispose();
    _name.dispose();
    _bannerArea.dispose();
    _failureArea.dispose();
    _sections.dispose();
    super.dispose();
  }

  void _retry() {
    _name.requestFocus();
    unawaited(context.read<UserProfileCubit>().load());
  }

  void _refresh({bool asked = false}) =>
      unawaited(context.read<UserProfileCubit>().refresh(asked: asked));

  /// With no profile on show the read puts the spinner in the failure's
  /// place, and its Try again, which may have the focus, goes.
  void _readAgain() {
    if (_failureArea.hasFocus) _name.requestFocus();
    _refresh();
  }

  /// Not under the form: the read as it closes comes after the save.
  void _onEdited(void _) {
    if (!mounted || !TickerMode.getValuesNotifier(context).value.enabled) {
      return;
    }
    _readAgain();
  }

  void _accessChanged() {
    _sectionsGo(context);
    setState(() => _access++);
    _watch.listChanged();
    _readAgainIfClosed();
  }

  void _readAgainIfClosed() =>
      unawaited(context.read<UserProfileCubit>().readAgainIfClosed());

  /// The part that goes by itself, if one does, that holds the control this
  /// page will be given focus back on.
  _Part? _rememberedPart() {
    final remembered = FocusScope.of(
      context,
      createDependency: false,
    ).focusedChild;
    if (remembered == null) return null;
    bool holds(FocusNode? area) => remembered.ancestors.contains(area);
    if (holds(_bannerArea)) return (section: null, access: _access);
    for (final section in widget.sections) {
      if (section.closesWithProfile && holds(_sections[section.id])) {
        return (section: section.id, access: _access);
      }
    }
    return null;
  }

  /// Whether [part] is still the one on the page.
  bool _stands(_Part part) {
    final state = context.read<UserProfileCubit>().state;
    if (part.section == null) return _outdated(state);
    return part.access == _access && state is! UserProfileClosed;
  }

  static bool _outdated(UserProfileState state) =>
      state is UserProfileOnShow && state.outdated;

  /// Before the frame that takes the banner away, while its button may have
  /// the focus.
  void _bannerGoes(BuildContext context) {
    if (!_bannerArea.hasFocus) return;
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => _name,
    );
  }

  static bool _closes(UserProfileState previous, UserProfileState current) =>
      previous is! UserProfileClosed && current is UserProfileClosed;

  /// Before the frame that drops the sections that close with the profile, or
  /// makes them afresh, while one of them may have the focus.
  void _sectionsGo(BuildContext context) {
    final inOne = widget.sections.any(
      (section) =>
          section.closesWithProfile &&
          (_sections[section.id]?.hasFocus ?? false),
    );
    if (!inOne) return;
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => _name,
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = BlocConsumer<UserProfileCubit, UserProfileState>(
      listenWhen: (previous, current) =>
          (_outdated(previous) && !_outdated(current)) ||
          _closes(previous, current),
      listener: (context, state) {
        if (!_outdated(state)) _bannerGoes(context);
        if (state is UserProfileClosed) _sectionsGo(context);
        _watch.listChanged();
      },
      builder: _buildState,
    );
    if (!widget.own) return page;
    return ReadAgainWhenUncovered(onUncovered: _readAgain, child: page);
  }

  Widget _buildState(BuildContext context, UserProfileState state) {
    final l10n = ProfileLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final profile = state is UserProfileShown ? state.profile : null;
    final closed = state is UserProfileClosed ? state : null;
    final seed = widget.seed;
    // A closed profile never falls back to the seed (#1507).
    final knownName = closed != null
        ? personName(username: closed.username)
        : profile == null
        ? seed?.name
        : personName(
                displayName: profile.displayName,
                username: profile.username,
              ) ??
              seed?.name;
    final name =
        knownName ?? (widget.own ? l10n.profileTitle : l10n.userProfileUnnamed);
    // Once the profile has shown, it is the person's own word: a display
    // name or an avatar they have since removed is not the seed's.
    final person = closed != null
        ? UserProfileSeed(userId: widget.userId, username: closed.username)
        : profile == null
        ? UserProfileSeed(
            userId: widget.userId,
            username: seed?.username,
            displayName: seed?.displayName,
            avatarUrl: seed?.avatarUrl,
          )
        : UserProfileSeed(
            userId: widget.userId,
            username: profile.username,
            displayName: profile.displayName,
            avatarUrl: profile.avatarUrl,
          );
    final onEdit = widget.onEdit;

    return BgePage(
      title: Text(name),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(
            key: UserProfileScreen.headerKey,
            name: name,
            known: knownName != null,
            profile: profile,
            avatarUrl: person.avatarUrl,
            nameFocus: _name,
          ),
          if (onEdit != null)
            Padding(
              key: const ValueKey('user_profile.edit_row'),
              padding: EdgeInsets.only(top: tokens.spaceMd),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  key: UserProfileScreen.editKey,
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(l10n.userProfileEdit),
                ),
              ),
            ),
          for (final part in _profilePart(context, state))
            Padding(
              key: ValueKey(('user_profile.part', part.key)),
              padding: EdgeInsets.only(top: tokens.spaceXl),
              child: part,
            ),
          // Keyed, so each keeps its element, and what it holds, as the
          // profile part above it and its neighbours come and go.
          for (final section in widget.sections)
            if (closed == null || !section.closesWithProfile)
              BgeGapAboveUnlessEmpty(
                key: ValueKey('user_profile.${section.id}'),
                gap: tokens.spaceXl,
                child: Focus(
                  focusNode: _sections.of(section.id),
                  includeSemantics: false,
                  child: KeyedSubtree(
                    key: ValueKey(section.closesWithProfile ? _access : 0),
                    child: section.build(context, person),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  /// What the read shows under the header: its own widgets, each with a key,
  /// and none when the profile has nothing to say.
  List<Widget> _profilePart(BuildContext context, UserProfileState state) {
    final l10n = ProfileLocalizations.of(context);
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return switch (state) {
      UserProfileLoading() => [
        Center(
          key: const ValueKey('loading'),
          child: BgeLoadingState(
            key: UserProfileScreen.loadingKey,
            label: widget.own ? l10n.profileLoading : l10n.userProfileLoading,
          ),
        ),
      ],
      UserProfileShown(:final profile, :final outdated, :final refreshing) => [
        if (outdated) _banner(l10n, refreshing: refreshing),
        if (_reachLine(l10n, profile) case final reach?)
          Text(reach, key: UserProfileScreen.reachKey, style: quiet),
        if (profile.bio?.trim().isNotEmpty ?? false)
          BgeMarkdown(
            key: UserProfileScreen.bioKey,
            markdown: profile.bio!,
            onOpenLink: widget.onOpenLink,
            imageAltLabel: l10n.userProfileImageAlt,
            // A fetched image would tell the bio's author who looked, and
            // when.
            loadsImages: false,
          ),
        if (UserProfileDetails.hasAnyOf(profile))
          UserProfileDetails(
            key: UserProfileScreen.detailsKey,
            profile: profile,
          ),
      ],
      UserProfileUnavailable() when widget.own => [
        Focus(
          key: const ValueKey('failure'),
          focusNode: _failureArea,
          child: BgeEmptyState(
            key: UserProfileScreen.notReadyKey,
            icon: Icons.hourglass_empty,
            title: l10n.profileNotReady,
            body: l10n.profileNotReadyBody,
            action: FilledButton(
              onPressed: _retry,
              child: Text(l10n.profileRetry),
            ),
          ),
        ),
      ],
      UserProfileClosed(:final outdated, :final refreshing) => [
        if (outdated) _banner(l10n, refreshing: refreshing),
        Text(
          l10n.userProfileClosed,
          key: UserProfileScreen.closedKey,
          style: quiet,
        ),
      ],
      UserProfileUnavailable() => [
        Text(
          l10n.userProfileUnavailable,
          key: UserProfileScreen.unavailableKey,
          style: quiet,
        ),
      ],
      UserProfileFailed(:final refused) => [
        Focus(
          key: const ValueKey('failure'),
          focusNode: _failureArea,
          child: BgeErrorState(
            key: UserProfileScreen.errorKey,
            icon: Icons.cloud_off_outlined,
            title: widget.own
                ? l10n.profileLoadFailed
                : l10n.userProfileLoadFailed,
            body: widget.own
                ? l10n.profileLoadFailedBody
                : refused
                ? l10n.userProfileRefusedBody
                : l10n.userProfileLoadFailedBody,
            retryLabel: l10n.profileRetry,
            onRetry: _retry,
            // Focus taken here would pass over Edit, which is above it.
            autofocus: !widget.own,
          ),
        ),
      ],
    };
  }

  /// Over what an earlier read gave, once a later one has failed.
  Widget _banner(ProfileLocalizations l10n, {required bool refreshing}) =>
      Focus(
        key: const ValueKey('banner'),
        focusNode: _bannerArea,
        child: BgeRefreshBanner(
          retryKey: UserProfileScreen.refreshKey,
          failedMessage: l10n.userProfileOutdated,
          inProgressLabel: l10n.userProfileRefreshing,
          retryLabel: l10n.profileRetry,
          refreshing: refreshing,
          onRetry: () => _refresh(asked: true),
        ),
      );

  /// "Shown to: Friends", on the user's own page: how the profile is set, in
  /// the form's own words. Null for a reach this app doesn't know.
  String? _reachLine(ProfileLocalizations l10n, UserProfile profile) {
    final reach = profile.reach;
    if (!widget.own || reach == null) return null;
    final copy = profileReachCopy(l10n, reach);
    if (copy == null) return null;
    return l10n.userProfileFact(l10n.profileReachLabel, copy.label);
  }
}

/// The avatar, the name and the line under it: the username, when a display
/// name is shown, and the pronouns, when there are some.
class _Header extends StatelessWidget {
  const _Header({
    required this.name,
    required this.known,
    required this.profile,
    required this.avatarUrl,
    required this.nameFocus,
    super.key,
  });

  /// The page's one picture of the person, so larger than a list row's.
  static const double _avatarSize = 64;

  final String name;

  /// Whether [name] is a person's own, not the generic one: initials of "This
  /// person" would name no one.
  final bool known;

  final UserProfile? profile;
  final String? avatarUrl;
  final FocusNode nameFocus;

  @override
  Widget build(BuildContext context) {
    final l10n = ProfileLocalizations.of(context);
    final theme = Theme.of(context);
    final profile = this.profile;

    // The username is shown again only where the name is not it.
    final showsDisplayName =
        profile != null && personName(displayName: profile.displayName) != null;
    final pronouns = profile?.pronouns?.trim();
    final parts = [
      if (profile != null && showsDisplayName)
        l10n.profileUsername(profile.username),
      if (pronouns != null && pronouns.isNotEmpty) pronouns,
    ];

    return Row(
      spacing: BgeTokens.of(context).spaceMd,
      children: [
        BgeAvatar(
          initials: known ? personInitials(name) : null,
          imageUrl: avatarUrl,
          size: _avatarSize,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Focus(
                focusNode: nameFocus,
                child: BgeHeading(
                  name,
                  // The app bar's title is the page's level 1 (#1101).
                  headingLevel: 2,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              if (parts.isNotEmpty)
                Text(
                  parts.join(l10n.userProfileMetaSeparator),
                  semanticsLabel: parts.join(
                    l10n.userProfileMetaSpokenSeparator,
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
