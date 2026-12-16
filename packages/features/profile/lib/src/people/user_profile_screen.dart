import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/l10n/profile_localizations.dart';
import 'package:profile/src/people/user_profile_cubit.dart';
import 'package:profile/src/people/user_profile_details.dart';
import 'package:profile/src/people/user_profile_state.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A section drawn under the profile for [person], built by the caller: the
/// friendship section and the collection preview come from other features,
/// which this one does not depend on (#540).
typedef UserProfileSlot = Widget Function(
  BuildContext context,
  UserProfileSeed person,
);

/// Another person's profile (#540): their avatar and name, their bio, and
/// how they play, as far as they have shared it with the viewer.
///
/// The page is the viewer's read of one person, held in memory: nothing is
/// stored, and it is read again each time the page opens.
///
/// ## The header
///
/// The name is the profile's, or, until it arrives or where there is none to
/// read, the [seed]'s: what the row that opened the page already knew. With
/// neither, the page says "This person". The avatar follows the same order.
///
/// ## States
///
/// Loading, with the header from the seed. The profile, with the bio and the
/// details. Hidden: the server has no profile the viewer may read, which is
/// an answer and not an error, and says so under the header. Failed: the
/// shared error state, with a retry, in place of the profile part only.
///
/// ## The slots
///
/// [friendSection] and [collectionSection] draw under the profile part in
/// every state, loading, hidden and failed too: they read for themselves, so
/// a person whose profile is hidden can still be added as a friend. They are
/// given the seed, or, with none, one made of the user id and, once the
/// profile has shown, its names.
///
/// ## Keeping keyboard focus
///
/// Try again goes as the read starts, and would take focus with it, so it
/// hands focus to the page's name, which is no Tab stop but is always there.
class UserProfileScreen extends StatelessWidget {
  const UserProfileScreen({
    required this.remote,
    required this.userId,
    required this.onOpenLink,
    this.seed,
    this.friendSection,
    this.collectionSection,
    super.key,
  });

  /// Key on the header: the avatar, the name and the lines under it.
  static const Key headerKey = Key('user_profile.header');

  /// Key on the bio.
  static const Key bioKey = Key('user_profile.bio');

  /// Key on the details.
  static const Key detailsKey = Key('user_profile.details');

  /// Key on the loading indicator.
  static const Key loadingKey = Key('user_profile.loading');

  /// Key on the error state.
  static const Key errorKey = Key('user_profile.error');

  /// Key on the line that says the profile is not shared.
  static const Key hiddenKey = Key('user_profile.hidden');

  final UserProfileRemoteDataSource remote;
  final String userId;

  /// What the opener knew of the person, or null for a restored page, a link
  /// or a notification.
  final UserProfileSeed? seed;

  /// Opens a link in the bio.
  final void Function(Uri uri) onOpenLink;

  final UserProfileSlot? friendSection;
  final UserProfileSlot? collectionSection;

  @override
  Widget build(BuildContext context) => BlocProvider<UserProfileCubit>(
    // Another person, or another server's read, is another page.
    key: ValueKey<(UserProfileRemoteDataSource, String)>((remote, userId)),
    create: (_) {
      final cubit = UserProfileCubit(remote: remote, userId: userId);
      unawaited(cubit.load());
      return cubit;
    },
    child: _View(
      userId: userId,
      seed: seed,
      onOpenLink: onOpenLink,
      friendSection: friendSection,
      collectionSection: collectionSection,
    ),
  );
}

class _View extends StatefulWidget {
  const _View({
    required this.userId,
    required this.seed,
    required this.onOpenLink,
    required this.friendSection,
    required this.collectionSection,
  });

  final String userId;
  final UserProfileSeed? seed;
  final void Function(Uri uri) onOpenLink;
  final UserProfileSlot? friendSection;
  final UserProfileSlot? collectionSection;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  /// On the page's name, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _name = FocusNode(
    debugLabel: 'user profile name',
    skipTraversal: true,
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _retry() {
    _name.requestFocus();
    unawaited(context.read<UserProfileCubit>().load());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ProfileLocalizations.of(context);
    final tokens = BgeTokens.of(context);

    return BlocBuilder<UserProfileCubit, UserProfileState>(
      builder: (context, state) {
        final profile = state is UserProfileShown ? state.profile : null;
        final seed = widget.seed;
        final knownName = profile == null
            ? seed?.name
            : personName(
                    displayName: profile.displayName,
                    username: profile.username,
                  ) ??
                  seed?.name;
        final name = knownName ?? l10n.userProfileUnnamed;
        // Once the profile has shown, it is the person's own word: a display
        // name or an avatar they have since removed is not the seed's.
        final person = profile == null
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
        final friendSection = widget.friendSection;
        final collectionSection = widget.collectionSection;

        return BgePage(
          title: Text(name),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: tokens.spaceXl,
            children: [
              _Header(
                key: UserProfileScreen.headerKey,
                name: name,
                known: knownName != null,
                profile: profile,
                avatarUrl: person.avatarUrl,
                nameFocus: _name,
              ),
              ..._profilePart(context, state),
              // Keyed, so each keeps its element, and what it holds, as the
              // profile part above it comes and goes.
              if (friendSection != null)
                KeyedSubtree(
                  key: const ValueKey('user_profile.friends'),
                  child: friendSection(context, person),
                ),
              if (collectionSection != null)
                KeyedSubtree(
                  key: const ValueKey('user_profile.collection'),
                  child: collectionSection(context, person),
                ),
            ],
          ),
        );
      },
    );
  }

  /// What the read shows under the header: its own widgets, none when the
  /// profile has nothing to say.
  List<Widget> _profilePart(BuildContext context, UserProfileState state) {
    final l10n = ProfileLocalizations.of(context);
    final theme = Theme.of(context);

    return switch (state) {
      UserProfileLoading() => [
        Center(
          child: BgeLoadingState(
            key: UserProfileScreen.loadingKey,
            label: l10n.userProfileLoading,
          ),
        ),
      ],
      UserProfileShown(:final profile) => [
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
      UserProfileHidden() => [
        Text(
          l10n.userProfileHidden,
          key: UserProfileScreen.hiddenKey,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      UserProfileFailed(:final refused) => [
        BgeErrorState(
          key: UserProfileScreen.errorKey,
          icon: Icons.cloud_off_outlined,
          title: l10n.userProfileLoadFailed,
          body: refused
              ? l10n.userProfileRefusedBody
              : l10n.userProfileLoadFailedBody,
          retryLabel: l10n.profileRetry,
          onRetry: _retry,
        ),
      ],
    };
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
