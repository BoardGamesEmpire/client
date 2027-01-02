import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:ui/ui.dart';

/// What became of the last answer about a plugin's permissions, for the foot
/// of the page (#237). Nothing while there is nothing to report.
///
/// Sends to the [PluginConsentBloc] above it.
class PluginConsentOutcomeBanner extends StatelessWidget {
  const PluginConsentOutcomeBanner({
    required this.state,
    required this.dismiss,
    super.key,
  });

  final PluginConsentState state;

  /// The Dismiss button's node, kept by the page so that it can tell when the
  /// button goes, and hold its focus through a new banner.
  final FocusNode dismiss;

  @override
  Widget build(BuildContext context) {
    final ready = state;
    if (ready is! PluginConsentReady) return const SizedBox.shrink();
    final outcome = ready.outcome;
    if (outcome == null) return const SizedBox.shrink();

    final l10n = PluginsLocalizations.of(context);
    final (message, tone) = switch (outcome) {
      PluginConsentRecorded(answers: [final answer]) => (
        switch (ready.permissionOf(answer.slug)?.reason ?? answer.slug) {
          final reason when answer.granted => l10n.pluginConsentAllowedOne(
            reason,
          ),
          final reason => l10n.pluginConsentRefusedOne(reason),
        },
        BgeBannerTone.success,
      ),
      PluginConsentRecorded(:final answers) => (
        l10n.pluginConsentAllowedMany(answers.length),
        BgeBannerTone.success,
      ),
      PluginConsentNotRecorded() => (
        l10n.pluginConsentNotSaved,
        BgeBannerTone.warning,
      ),
      PluginConsentChangedMeanwhile() => (
        l10n.pluginRefusedConsentChanged,
        BgeBannerTone.warning,
      ),
      PluginConsentRefusal(:final refusal) => (
        pluginRefusalCopy(l10n, refusal),
        BgeBannerTone.error,
      ),
      PluginConsentForbidden() => (
        l10n.pluginChangeRefused,
        BgeBannerTone.error,
      ),
    };

    return BgeInlineBanner(
      // A new banner for each answer: a live region speaks only when it
      // appears or changes.
      key: ValueKey<int>(ready.answers),
      message: message,
      tone: tone,
      action: TextButton(
        focusNode: dismiss,
        onPressed: () => context.read<PluginConsentBloc>().add(
          const PluginConsentOutcomeDismissed(),
        ),
        child: Text(l10n.pluginDismiss),
      ),
    );
  }
}
