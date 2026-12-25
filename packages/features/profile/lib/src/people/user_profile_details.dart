import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:profile/l10n/profile_localizations.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What a person has told the viewer about how they play (#540): where they
/// are, how many players they like, their house rules, and whether they
/// teach, welcome new players or host. The user's own page shows them the
/// same (#1477).
///
/// Each is a plain statement and its own semantics node. A field the person
/// left empty, and a switch that is off, are left out, so nothing reads as a
/// "no" the person never said. The owner-only fields (reach, search, dietary
/// restrictions and accessibility needs) are never shown here, whatever the
/// profile holds.
class UserProfileDetails extends StatelessWidget {
  const UserProfileDetails({required this.profile, super.key});

  /// Whether [profile] has anything for [UserProfileDetails] to show.
  static bool hasAnyOf(UserProfile profile) =>
      _text(profile.location) != null ||
      profile.preferredPlayerCount != null ||
      _text(profile.houseRulesPreference) != null ||
      profile.willingToTeach ||
      profile.openToNewPlayers ||
      profile.hostingCapability;

  final UserProfile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = ProfileLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium;
    final location = _text(profile.location);
    final players = profile.preferredPlayerCount;
    final houseRules = _text(profile.houseRulesPreference);

    final statements = [
      if (location != null)
        l10n.userProfileFact(l10n.profileLocationLabel, location),
      if (players != null)
        l10n.userProfileFact(l10n.profilePlayerCountLabel, '$players'),
      if (houseRules != null)
        l10n.userProfileFact(l10n.profileHouseRulesLabel, houseRules),
      if (profile.willingToTeach) l10n.profileWillingToTeachLabel,
      if (profile.openToNewPlayers) l10n.profileOpenToNewPlayersLabel,
      if (profile.hostingCapability) l10n.profileHostingLabel,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: tokens.spaceXs,
      children: [
        for (final statement in statements) Text(statement, style: style),
      ],
    );
  }

  static String? _text(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
