import 'package:flutter/material.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/entry/collection_reach_copy.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Who can see a collection entry (#264), as a field of the add and edit
/// sheets: a heading, the five rungs of [Reach.ladder] as `BgeReachOptions`
/// in the words written for entries, and under them the note that households
/// the owner shares their games with always see it.
///
/// The control named [formControlName] holds the rung chosen, and null for
/// none, which with [offerUnchanged] is the option that leaves the reach as
/// it is. [offerUnchanged] is for a reach this app couldn't read: the option
/// comes first, in its words, and null is its value.
///
/// With [readOnly], for a form whose submission is in flight, the options
/// stay enabled and in the focus order and ignore a change (STYLE_GUIDE §4).
///
/// Where [friendsSeeCollection] is false, a second note says that the user's
/// privacy settings keep friends, and those further out, from the whole
/// collection (#1332). It isn't announced: it says how things stand, not
/// what the user just did. Offline it isn't shown: the setting can't be
/// checked, and the form is as it is without it.
///
/// The heading is a heading at level 2: a pop-up's own title is level 1, and
/// its body's headings are 2 and deeper (STYLE_GUIDE §5).
class CollectionReachField extends StatelessWidget {
  const CollectionReachField({
    required this.formControlName,
    required this.keyPrefix,
    this.offerUnchanged = false,
    this.readOnly = false,
    this.onPicked,
    this.friendsSeeCollection,
    super.key,
  });

  /// The `FormControl<Reach>` that holds the choice.
  final String formControlName;

  /// The start of every option's key, as `BgeReachOptions.optionKey` builds
  /// it.
  final String keyPrefix;

  /// Whether the first option leaves the reach as it is.
  final bool offerUnchanged;

  /// Whether a submission is in flight.
  final bool readOnly;

  /// Told when the person picks an option, which a change the form makes
  /// itself to the control is not.
  final ValueChanged<Reach?>? onPicked;

  /// Whether the user's privacy settings let friends see their collection, or
  /// null while that isn't known.
  final bool? friendsSeeCollection;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);
    final noteStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BgeHeading(
          l10n.collectionReachHeading,
          headingLevel: 2,
          style: theme.textTheme.titleMedium,
        ),
        const BgeGap.sm(),
        ReactiveValueListenableBuilder<Reach>(
          formControlName: formControlName,
          builder: (context, control, _) => BgeReachOptions(
            keyPrefix: keyPrefix,
            value: control.value,
            offered: Reach.ladder,
            unchanged: offerUnchanged
                ? collectionReachUnchangedCopy(l10n)
                : null,
            copy: (reach) => collectionReachCopy(l10n, reach),
            readOnly: readOnly,
            onChanged: (reach) {
              control.value = reach;
              onPicked?.call(reach);
            },
          ),
        ),
        const BgeGap.sm(),
        Text(l10n.collectionReachNote, style: noteStyle),
        if (friendsSeeCollection == false &&
            !BgeConnectivityScope.offlineOf(context)) ...[
          const BgeGap.sm(),
          Text(
            l10n.collectionReachHiddenFromFriends(
              collectionReachCopy(l10n, Reach.public)!.label,
            ),
            style: noteStyle,
          ),
        ],
      ],
    );
  }
}
