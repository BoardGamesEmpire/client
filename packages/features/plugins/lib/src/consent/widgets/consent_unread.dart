import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Stands in for a plugin's permissions while they are read, and says so when
/// they couldn't be, with a way to read them again (#237). Nothing once they
/// are read, or when the page itself says why they can't be.
///
/// Sends to the [PluginConsentBloc] above it.
class PluginConsentUnread extends StatelessWidget {
  const PluginConsentUnread({required this.state, super.key});

  static const Key retryKey = Key('plugin_consent.retry');

  final PluginConsentState state;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final content = switch (state) {
      PluginConsentLoading() => Row(
        children: [
          const BgeSpinner(tint: BgeSpinnerTint.theme),
          const BgeGap.sm(axis: Axis.horizontal),
          Expanded(child: Text(l10n.pluginConsentLoading)),
        ],
      ),
      PluginConsentFailed(:final refusal, :final retrying) => BgeInlineBanner(
        tone: BgeBannerTone.warning,
        message: refusal == null
            ? l10n.pluginConsentLoadFailed
            : pluginRefusalCopy(l10n, refusal),
        // The page opens at its head, and this is one part of it.
        reveal: false,
        action: BgeInertButton(
          inert: retrying,
          label: retrying ? l10n.pluginConsentLoading : l10n.pluginRetry,
          onPressed: () => context.read<PluginConsentBloc>().add(
            const PluginConsentLoadRequested(),
          ),
          builder: (context, focusNode, onPressed) => TextButton(
            key: retryKey,
            focusNode: focusNode,
            onPressed: onPressed,
            style: retrying
                ? BgeInertButton.heldStyle(context, muted: false)
                : null,
            child: Text(
              retrying ? l10n.pluginConsentLoading : l10n.pluginRetry,
            ),
          ),
        ),
      ),
      PluginConsentReady() ||
      PluginConsentDenied() ||
      PluginConsentGone() => null,
    };
    if (content == null) return const SizedBox.shrink();
    return PluginSection(
      heading: l10n.pluginReviewPermissionsHeading,
      children: [content],
    );
  }
}
