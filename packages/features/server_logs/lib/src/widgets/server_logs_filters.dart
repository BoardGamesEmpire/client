import 'package:flutter/material.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/bloc/server_logs_event.dart';
import 'package:server_logs/src/bloc/server_logs_state.dart';
import 'package:server_logs/src/record/server_log_text.dart';
import 'package:server_logs/src/screens/server_logs_screen.dart';
import 'package:server_logs/src/widgets/server_log_level_label.dart';
import 'package:server_logs/src/wire/server_log_level.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the logs page shows and says, above its list (#1527): the levels
/// followed, the process roles shown, the search, whether new records are read
/// out, and the buttons that copy what is shown and open or close it all.
class ServerLogsFilters extends StatelessWidget {
  const ServerLogsFilters({
    required this.state,
    required this.onEvent,
    required this.allOpen,
    required this.onAllOpen,
    super.key,
  });

  final ServerLogsState state;
  final ValueChanged<ServerLogsEvent> onEvent;

  /// Whether records are open unless the reader closes one.
  final bool allOpen;

  /// Opens every record and those still to come, or closes them.
  final VoidCallback onAllOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final verbose =
        state.levels.contains(ServerLogLevel.debug) ||
        state.levels.contains(ServerLogLevel.trace);

    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Chips(
            heading: l10n.serverLogsLevels,
            children: [
              // The most severe first, as a reader looks for those first.
              for (final level in ServerLogLevel.values.reversed)
                _Chip(
                  key: ServerLogsScreen.levelKey(level),
                  label: serverLogLevelName(l10n, level),
                  selected: state.levels.contains(level),
                  onPressed: () => onEvent(ServerLogsLevelToggled(level)),
                ),
            ],
          ),
          if (verbose) ...[
            const BgeGap.xs(),
            BgeNoteText(l10n.serverLogsVerboseNote),
          ],
          const BgeGap.md(),
          _Chips(
            heading: l10n.serverLogsRoles,
            children: [
              for (final role in state.roles)
                _Chip(
                  key: ServerLogsScreen.roleKey(role),
                  label: serverLogRoleName(l10n, role),
                  selected: !state.hiddenRoles.contains(role),
                  onPressed: () => onEvent(ServerLogsRoleToggled(role)),
                ),
            ],
          ),
          const BgeGap.md(),
          BgeSearchField(
            fieldKey: ServerLogsScreen.searchKey,
            label: l10n.serverLogsSearch,
            clearLabel: l10n.serverLogsSearchClear,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (query) => onEvent(ServerLogsQueryChanged(query)),
          ),
          const BgeGap.sm(),
          BgeRowFocusRing(
            outsideSides: true,
            builder: (context, row) => SwitchListTile(
              key: ServerLogsScreen.announceKey,
              focusNode: row.focusNode,
              onFocusChange: row.onFocusChange,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.serverLogsAnnounce),
              subtitle: Text(l10n.serverLogsAnnounceHelp),
              value: state.announces,
              onChanged: (_) => onEvent(const ServerLogsAnnounceToggled()),
            ),
          ),
          const BgeGap.sm(),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              spacing: tokens.spaceSm,
              runSpacing: tokens.spaceSm,
              children: [
                _CopyShown(state: state),
                _AllOpen(open: allOpen, onPressed: onAllOpen),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A group of chips under its heading.
class _Chips extends StatelessWidget {
  const _Chips({required this.heading, required this.children});

  final String heading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      BgeHeading(
        heading,
        headingLevel: 2,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Wrap(
        spacing: BgeTokens.of(context).spaceSm,
        children: children,
      ),
    ],
  );
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilterChip(
    chipAnimationStyle: BgeMotion.chipAnimationStyleOf(context),
    // A chip is one line tall, so a long label scales down rather than being
    // cut.
    label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
    selected: selected,
    onSelected: (_) => onPressed(),
  );
}

/// Opens or closes every record. There with none shown too, as it is also about
/// those still to come.
class _AllOpen extends StatelessWidget {
  const _AllOpen({required this.open, required this.onPressed});

  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final label = open ? l10n.serverLogsCollapseAll : l10n.serverLogsExpandAll;

    return BgeInertButton(
      inert: false,
      label: label,
      onPressed: onPressed,
      builder: (context, focusNode, onPressed) => OutlinedButton.icon(
        key: ServerLogsScreen.expandAllKey,
        focusNode: focusNode,
        onPressed: onPressed,
        icon: Icon(open ? Icons.unfold_less : Icons.unfold_more),
        label: Text(label),
      ),
    );
  }
}

/// Copies what the filters let through. With nothing shown it stays, inert,
/// so that it keeps the focus it has.
class _CopyShown extends StatelessWidget {
  const _CopyShown({required this.state});

  final ServerLogsState state;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final inert = state.entries.isEmpty;

    return BgeCopyAction.lazy(
      textOf: () => serverLogEntriesText(state.entries),
      copiedMessage: l10n.serverLogsCopyShownDone,
      failedMessage: l10n.serverLogsCopyShownFailed,
      builder: (context, copy) => BgeInertButton(
        inert: inert,
        label: l10n.serverLogsCopyShown,
        onPressed: copy,
        builder: (context, focusNode, onPressed) => OutlinedButton.icon(
          key: ServerLogsScreen.copyShownKey,
          focusNode: focusNode,
          style: inert
              ? BgeInertButton.heldStyle(context, outlined: true)
              : null,
          onPressed: onPressed,
          icon: const Icon(Icons.copy_outlined),
          label: Text(l10n.serverLogsCopyShown),
        ),
      ),
    );
  }
}
