import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';
import 'package:plugins/src/settings/schema/settings_issue_paths.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:ui/ui.dart';

/// What became of the last answer about a plugin's permissions, for the foot
/// of the page (#237). Nothing while there is nothing to report.
///
/// Sends to the [PluginConsentBloc] above it.
class PluginConsentOutcomeBanner extends StatelessWidget {
  const PluginConsentOutcomeBanner({
    required this.state,
    required this.unit,
    required this.dismiss,
    super.key,
  });

  final PluginConsentState state;

  /// Whose answers these are, as what a refusal asks for depends on it.
  final PluginUnit unit;

  /// The Dismiss button's node, kept by the page so that it can tell when the
  /// button goes, and hold its focus through a new banner.
  final FocusNode dismiss;

  @override
  Widget build(BuildContext context) {
    final ready = state;
    if (ready is! PluginConsentShown) return const SizedBox.shrink();
    final outcome = ready.outcome;
    if (outcome == null) return const SizedBox.shrink();

    final l10n = PluginsLocalizations.of(context);
    final name = ready.name;
    final (message, tone) = switch (outcome) {
      PluginConsentRecorded(answers: [final answer]) => (
        switch (_reasonOf(ready, answer.slug)) {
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
      PluginConsentPreConsentRecorded(:final answers) => (
        l10n.pluginConsentPreConsented(answers.length),
        BgeBannerTone.success,
      ),
      PluginConsentUpdateGone() => (
        l10n.pluginConsentUpdateGone,
        BgeBannerTone.warning,
      ),
      PluginConsentNotRecorded() => (
        l10n.pluginConsentNotSaved,
        BgeBannerTone.warning,
      ),
      PluginConsentSwitched(:final on) => (
        on ? l10n.pluginSwitchedOn(name) : l10n.pluginSwitchedOff(name),
        BgeBannerTone.success,
      ),
      PluginConsentSwitchedUnsaved(:final unconfirmed, :final issues) => (
        [
          if (unconfirmed)
            l10n.pluginSwitchedOnUnconfirmed(name, _placeOf(ready))
          else
            l10n.pluginSwitchedOnUnsaved(name, _placeOf(ready)),
          ..._issueLines(l10n, ready, issues),
        ].join('\n'),
        BgeBannerTone.warning,
      ),
      PluginConsentNotSwitched(:final on) => (
        on ? l10n.pluginSwitchOnFailed(name) : l10n.pluginSwitchOffFailed(name),
        BgeBannerTone.warning,
      ),
      PluginConsentSwitchOffUnconfirmed() => (
        l10n.pluginSwitchOffUnconfirmed(name),
        BgeBannerTone.warning,
      ),
      PluginConsentChangedMeanwhile() => (
        l10n.pluginRefusedConsentChanged,
        BgeBannerTone.warning,
      ),
      PluginConsentRefusal(:final refusal) => (
        pluginRefusalCopyAt(l10n, refusal, unit),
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

  /// What the plugin asks for under [slug], in its own words.
  static String _reasonOf(PluginConsentShown state, String slug) =>
      state is PluginConsentReady
      ? state.permissionOf(slug)?.reason ?? slug
      : slug;

  /// Where on its page a plugin that is on is changed: the message's `place`.
  static String _placeOf(PluginConsentShown state) {
    if (state is! PluginConsentReady) return 'none';
    final permissions = state.surface.permissions.any(
      (permission) => !permission.required && permission.answerable,
    );
    return switch ((permissions, state.opensSettings)) {
      (true, true) => 'both',
      (true, false) => 'permissions',
      (false, true) => 'settings',
      (false, false) => 'none',
    };
  }

  /// The server's own words about each of [issues], after the name of the
  /// field it is about.
  static List<String> _issueLines(
    PluginsLocalizations l10n,
    PluginConsentShown state,
    List<PluginSettingsIssue> issues,
  ) {
    final settings = switch (state) {
      PluginConsentReady(
        settings: PluginUnitSettingsRead(:final settings?),
      ) =>
        settings,
      _ => null,
    };
    if (settings == null) return [for (final issue in issues) issue.message];
    final plan = planSettingsForm(settings);
    final labels = {
      if (plan case SettingsFields(:final fields))
        for (final field in fields) ...{
          field.pointer: field.label,
          if (field is GroupSetting)
            for (final child in field.children) child.pointer: child.label,
        },
      for (final secret in settings.secrets)
        'secrets.${secret.name}': secret.label,
    };
    final (:byField, :unplaced) = placeSettingsIssues(
      plan,
      [for (final secret in settings.secrets) secret.name],
      issues,
    );
    return [
      for (final MapEntry(key: target, value: messages) in byField.entries)
        for (final message in messages)
          switch (labels[target]) {
            final label? => l10n.pluginSettingsIssueNamed(label, message),
            null => message,
          },
      ...unplaced,
    ];
  }
}
