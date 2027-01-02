import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/critical_confirmation.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The permissions a plugin requires of a unit and doesn't have, with one
/// Accept for every one that can be allowed here (#237). Nothing while it
/// lacks none.
///
/// Where none can be allowed here there is no Accept and no Decline: each row
/// says who or what it waits for (#1370).
///
/// Sends to the [PluginConsentBloc] above it.
class PluginReviewSection extends StatelessWidget {
  const PluginReviewSection({
    required this.state,
    this.mayAnswer = true,
    this.enabled = true,
    this.onDecline,
    this.declineNote,
    super.key,
  });

  static const Key acceptKey = Key('plugin_consent.accept');
  static const Key declineKey = Key('plugin_consent.decline');

  final PluginConsentReady state;

  /// Whether the caller may answer for the unit. Without it the permissions
  /// are only to be read.
  final bool mayAnswer;

  /// Whether an answer can be given now, the connection and the consent's own
  /// writes apart.
  final bool enabled;

  /// Asks whether to turn the review down, and does. Null where it can't be,
  /// as for the server.
  final VoidCallback? onDecline;

  /// What to do in place of accepting, where there is no [onDecline]. Not
  /// said where there is nothing to accept.
  final String? declineNote;

  Future<void> _accept(BuildContext context) async {
    if (state.busy) return;
    final bloc = context.read<PluginConsentBloc>();
    final allowed = state.acceptable;
    final shown = state.surface;
    if (!await confirmCritical(context, allowed) || bloc.isClosed) return;
    bloc.add(
      PluginConsentReviewed(
        shown: shown,
        answers: [
          for (final permission in allowed)
            PluginConsentAnswer.to(permission, granted: true),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final outstanding = state.outstanding;
    if (outstanding.isEmpty) return const SizedBox.shrink();

    final l10n = PluginsLocalizations.of(context);
    final note = state.acceptable.isEmpty ? null : declineNote;
    return PluginSection(
      heading: l10n.pluginConsentReviewHeading,
      children: [
        Text(l10n.pluginConsentReviewIntro),
        const BgeGap.sm(),
        for (final entry in outstanding) ...[
          PermissionRow(
            // This, the feature and the risk are those an answer goes out on.
            // The entry is from another read, which a change can come between.
            reason: state.permissionOf(entry.slug)?.reason ?? entry.reason,
            facts: PermissionFacts(
              slug: entry.slug,
              required: true,
              feature: pluginFeatureLabel(
                state.surface.features,
                state.permissionOf(entry.slug)?.feature ?? entry.feature,
              ),
              risk:
                  state.permissionOf(entry.slug)?.riskLevel ?? entry.riskLevel,
              standing: [
                ...pluginEntryStanding(
                  l10n,
                  entry,
                  state.permissionOf(entry.slug),
                ),
                if (mayAnswer && state.needsNewerApp(entry.slug))
                  l10n.pluginConsentNeedsNewerApp,
              ],
            ),
          ),
          const BgeGap.md(),
        ],
        if (mayAnswer) ...[
          if (state.acceptable.isNotEmpty) ...[
            _acceptButton(context),
            const BgeGap.sm(),
            if (onDecline case final onDecline?)
              _declineButton(context, onDecline),
          ],
          if (onDecline == null && note != null) Text(note),
        ],
      ],
    );
  }

  Widget _acceptButton(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final accepting = state.writing is PluginConsentReviewing;
    final available = enabled && (accepting || !state.busy);
    final label = accepting
        ? l10n.pluginConsentAccepting
        : l10n.pluginConsentAccept;

    return BgeOnlineOnly(
      key: const ValueKey('accept'),
      enabled: available,
      child: BgeInertButton(
        inert: accepting,
        label: label,
        onPressed: available && !BgeConnectivityScope.offlineOf(context)
            ? () => unawaited(_accept(context))
            : null,
        builder: (context, focusNode, onPressed) => BgeBusyInView(
          busy: accepting,
          child: FilledButton.icon(
            key: acceptKey,
            focusNode: focusNode,
            onPressed: onPressed,
            style: accepting
                ? BgeInertButton.heldStyle(context, muted: false)
                : null,
            icon: accepting ? const BgeSpinner() : const Icon(Icons.check),
            label: Text(label),
          ),
        ),
      ),
    );
  }

  Widget _declineButton(BuildContext context, VoidCallback onDecline) {
    final l10n = PluginsLocalizations.of(context);
    final declining = state.writing is PluginConsentDeclining;
    final available = enabled && (declining || !state.busy);
    final label = declining
        ? l10n.pluginConsentDeclining
        : l10n.pluginConsentDecline;

    return BgeOnlineOnly(
      key: const ValueKey('decline'),
      enabled: available,
      // Accept's says it for both.
      showNote: false,
      child: BgeInertButton(
        inert: declining,
        label: label,
        onPressed: available && !BgeConnectivityScope.offlineOf(context)
            ? onDecline
            : null,
        builder: (context, focusNode, onPressed) => BgeBusyInView(
          busy: declining,
          child: TextButton.icon(
            key: declineKey,
            focusNode: focusNode,
            onPressed: onPressed,
            style: declining
                ? BgeInertButton.heldStyle(context, muted: false)
                : null,
            icon: declining ? const BgeSpinner() : const Icon(Icons.close),
            label: Text(label),
          ),
        ),
      ),
    );
  }
}
