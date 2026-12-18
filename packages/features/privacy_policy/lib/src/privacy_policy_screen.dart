import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart' show Bidi;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_policy/l10n/privacy_policy_localizations.dart';
import 'package:privacy_policy/src/privacy_policy_cubit.dart';
import 'package:privacy_policy/src/privacy_policy_state.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The active server's privacy policy (#593): who it is the policy of, when
/// its text last changed, and the text itself.
///
/// Anyone may read it, signed in or not, so the page asks nothing of the
/// session. The caller provides the [PrivacyPolicyCubit], which reads it; the
/// screen only draws what the cubit holds. Nothing is kept on the device and
/// there is nothing to acknowledge: the page is for reading, and the reader
/// is never asked to have read it.
///
/// ## What it shows
///
/// The server's name, then the date the text last changed, as a date in UTC:
/// a policy file's date is midnight UTC, and the reader's own zone would show
/// the day before it west of UTC. Where the policy can be read in more than
/// one language, a button names the language shown and opens a list of them
/// (`showBgePopup`; a `DropdownMenu` clips at 320dp and 200% text). Then the
/// text, as [BgeMarkdown] with no image fetched: an operator's text must not
/// tell an image host who read it. A link opens outside the app, through
/// [onOpenLink].
///
/// The language shown is the one the server served, which can differ from the
/// one asked for. The switcher marks that one. The text runs in that
/// language's direction and a screen reader reads it in that language, while
/// the page around it stays in the app's: an Arabic policy in an English app
/// is drawn right to left under left-to-right controls.
///
/// ## States
///
/// The first read shows Loading, a spinner named for a screen reader. Failed
/// shows the shared error state with a retry. A control that was pressed is
/// never taken away to show that its press is running (STYLE_GUIDE §5):
///
/// - Try again stays, inert, with the failure on screen, until the answer
///   arrives.
/// - A language chosen from the list keeps the policy being read on screen,
///   with the language button inert and saying which language it is waiting
///   for.
///
/// ## Keeping keyboard focus
///
/// Both pressed controls stay, so they keep focus. Two swaps take the pressed
/// control away: Try again once the policy arrives, and the language button
/// once a switch fails. If focus was in the body then, it goes to the body
/// itself for the first, which is no Tab stop, so the next Tab goes on from
/// the top of the page; and for the second it is released so the failure's own
/// Try again, which takes focus as it appears, has it.
class PrivacyPolicyScreen extends StatefulWidget {
  const PrivacyPolicyScreen({
    required this.serverName,
    required this.onOpenLink,
    this.onLeave,
    super.key,
  });

  /// Key on the loading indicator.
  static const Key loadingKey = Key('privacy_policy.loading');

  /// Key on the error state.
  static const Key errorKey = Key('privacy_policy.error');

  /// Key on the button that opens the list of languages.
  static const Key languageButtonKey = Key('privacy_policy.language');

  /// Key on the policy's text.
  static const Key textKey = Key('privacy_policy.text');

  /// The debug label of the focus node that holds focus while a read runs.
  static const String pageFocusLabel = 'privacy policy page';

  /// The name the server gives itself.
  final String serverName;

  /// Opens a link in the policy's text, outside the app.
  final void Function(Uri uri) onOpenLink;

  /// Where Back goes when the page is the only one, as when a browser opens
  /// it at its address: there is no page to pop to, and without this the app
  /// bar has no Back at all. Null leaves the page with none then.
  final VoidCallback? onLeave;

  @override
  State<PrivacyPolicyScreen> createState() => _PrivacyPolicyScreenState();
}

class _PrivacyPolicyScreenState extends State<PrivacyPolicyScreen> {
  /// On the page's body, which takes focus only when sent there: it is no Tab
  /// stop. Where focus waits when the control that had it goes (see Keeping
  /// keyboard focus, above).
  final FocusNode _page = FocusNode(
    debugLabel: PrivacyPolicyScreen.pageFocusLabel,
    skipTraversal: true,
  );

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _retry() => unawaited(context.read<PrivacyPolicyCubit>().retry());

  /// Keeps the reader's place when the control they pressed goes with the
  /// state it was in: Try again once the policy arrives, or the language
  /// button once a switch fails. A press that stays on screen needs nothing,
  /// as the control holds focus itself while it is inert.
  ///
  /// Not when focus is elsewhere, on the app bar's Back, say: that is the
  /// reader's own choice.
  void _keepPlace(PrivacyPolicyState state) {
    if (!_page.hasFocus) return;
    if (state is PrivacyPolicyFailed) {
      // The failure's Try again takes focus as it appears, so long as the
      // language button has given it up.
      FocusManager.instance.primaryFocus?.unfocus();
    } else {
      _page.requestFocus();
    }
  }

  Future<void> _chooseLanguage(PrivacyPolicy policy) async {
    final l10n = PrivacyPolicyLocalizations.of(context);
    final cubit = context.read<PrivacyPolicyCubit>();
    final tag = await showBgePopup<String>(
      context,
      semanticLabel: l10n.privacyPolicyChooseLanguage,
      builder: (_) => _LanguageList(
        tags: _askableTags(policy),
        selected: policy.language,
      ),
    );
    // The page may have gone while the list was open, and the language shown
    // needs no read again.
    if (tag == null || !mounted || tag == policy.language) return;
    unawaited(cubit.load(lang: tag));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PrivacyPolicyLocalizations.of(context);
    final tokens = BgeTokens.of(context);

    final onLeave = widget.onLeave;
    final alone = !(ModalRoute.of(context)?.canPop ?? false);

    return BgePage(
      title: Text(l10n.privacyPolicyTitle),
      leading: alone && onLeave != null ? BackButton(onPressed: onLeave) : null,
      child: Focus(
        focusNode: _page,
        // The body is no control: it holds focus for a screen reader's sake
        // only through the node it hands out, and says nothing of its own.
        includeSemantics: false,
        child: BlocConsumer<PrivacyPolicyCubit, PrivacyPolicyState>(
          // The two swaps that take the pressed control away.
          listenWhen: (previous, current) =>
              (previous is PrivacyPolicyFailed &&
                  current is PrivacyPolicyLoaded) ||
              (previous is PrivacyPolicyLoaded &&
                  current is PrivacyPolicyFailed),
          listener: (context, state) => _keepPlace(state),
          builder: (context, state) => switch (state) {
            PrivacyPolicyLoading() => Center(
              child: BgeLoadingState(
                key: PrivacyPolicyScreen.loadingKey,
                label: l10n.privacyPolicyLoading,
              ),
            ),
            PrivacyPolicyLoaded(:final policy, :final switchingTo) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: tokens.spaceMd,
              children: [
                _Header(serverName: widget.serverName, policy: policy),
                if (_askableTags(policy).length > 1)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _LanguageButton(
                      key: PrivacyPolicyScreen.languageButtonKey,
                      shown: policy.language,
                      switchingTo: switchingTo,
                      onPressed: () => unawaited(_chooseLanguage(policy)),
                    ),
                  ),
                _InItsLanguage(
                  tag: policy.language,
                  child: BgeMarkdown(
                    key: PrivacyPolicyScreen.textKey,
                    markdown: policy.markdown,
                    onOpenLink: widget.onOpenLink,
                    imageAltLabel: l10n.privacyPolicyImageAlt,
                    // The app bar's title is level 1.
                    headingBaseLevel: 2,
                    // A fetched image would tell its host who read the
                    // policy, and when.
                    loadsImages: false,
                  ),
                ),
              ],
            ),
            PrivacyPolicyFailed(:final retrying) => BgeErrorState(
              key: PrivacyPolicyScreen.errorKey,
              icon: Icons.cloud_off_outlined,
              title: l10n.privacyPolicyLoadFailed,
              body: l10n.privacyPolicyLoadFailedBody,
              retryLabel: l10n.privacyPolicyRetry,
              retryProgressLabel: l10n.privacyPolicyRetrying,
              retrying: retrying,
              onRetry: _retry,
            ),
          },
        ),
      ),
    );
  }
}

/// The button that opens the list of languages. While a switch reads, it
/// stays, inert and saying so, and keeps the focus it had (STYLE_GUIDE §5:
/// a control is held, not hidden).
class _LanguageButton extends StatelessWidget {
  const _LanguageButton({
    required this.shown,
    required this.switchingTo,
    required this.onPressed,
    super.key,
  });

  /// The language of the text on screen.
  final String shown;

  /// The language being read in its place, or null at rest.
  final String? switchingTo;

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = PrivacyPolicyLocalizations.of(context);
    final switching = switchingTo;
    final label = switching == null
        ? l10n.privacyPolicyLanguage(shown)
        : l10n.privacyPolicySwitching(switching);

    return BgeInertButton(
      inert: switching != null,
      label: label,
      onPressed: onPressed,
      builder: (context, focusNode, onPressed) => OutlinedButton.icon(
        focusNode: focusNode,
        style: switching == null
            ? null
            : BgeInertButton.heldStyle(context, muted: false, outlined: true),
        onPressed: onPressed,
        icon: switching == null
            ? const Icon(Icons.translate)
            : const _SwitchSpinner(),
        label: Text(label),
      ),
    );
  }
}

/// The language button's icon while a switch reads: a spinner scaled with the
/// label beside it, in the button's icon colour, and mute to a screen reader,
/// since the button's name says what it is doing.
class _SwitchSpinner extends StatelessWidget {
  const _SwitchSpinner();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: BgeTextScale.clampedOf(
        context,
      ).scale(BgeTokens.of(context).spaceMd),
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: IconTheme.of(context).color,
      ),
    ),
  );
}

/// [child], text in the language [tag], in that language's direction and
/// read by a screen reader in that language. A tag that names no language
/// leaves [child] in the app's.
class _InItsLanguage extends StatelessWidget {
  const _InItsLanguage({required this.tag, required this.child});

  final String tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final locale = _localeOf(tag);
    if (locale == null) return child;
    return Semantics(
      localeForSubtree: locale,
      child: Directionality(
        textDirection: Bidi.isRtlLanguage(tag)
            ? TextDirection.rtl
            : TextDirection.ltr,
        child: child,
      ),
    );
  }
}

/// [tag] as a locale: its language, and its script and region where it has
/// them. Null when it starts with no language, as `*` does.
Locale? _localeOf(String tag) {
  final parts = tag.split(RegExp('[-_]'));
  final language = parts.first.toLowerCase();
  if (!RegExp(r'^[a-z]{2,3}$').hasMatch(language)) return null;
  String? script;
  String? region;
  for (final part in parts.skip(1)) {
    if (RegExp(r'^[A-Za-z]{4}$').hasMatch(part)) {
      script = part[0].toUpperCase() + part.substring(1).toLowerCase();
    } else if (RegExp(r'^([A-Za-z]{2}|[0-9]{3})$').hasMatch(part)) {
      region = part.toUpperCase();
    }
  }
  return Locale.fromSubtags(
    languageCode: language,
    scriptCode: script,
    countryCode: region,
  );
}

/// The languages the reader may ask for: the policy's own, less any tag the
/// server would refuse as too long, which a server that sent one would
/// otherwise turn into a request that cannot be sent.
List<String> _askableTags(PrivacyPolicy policy) => [
  for (final tag in policy.availableLanguages)
    if (tag.length <= PrivacyPolicyRemoteDataSource.langMaxLength) tag,
];

/// Whose policy this is, and when its text last changed.
class _Header extends StatelessWidget {
  const _Header({required this.serverName, required this.policy});

  final String serverName;
  final PrivacyPolicy policy;

  @override
  Widget build(BuildContext context) {
    final l10n = PrivacyPolicyLocalizations.of(context);
    final theme = Theme.of(context);
    // In UTC: a policy file's date is midnight UTC, and the reader's own zone
    // would put it on the day before it west of UTC. Formatted by the
    // localizations, in the language they resolved to, so the date and the
    // sentence around it agree.
    final date = policy.updatedAt.toUtc();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.privacyPolicyServer(serverName),
          style: theme.textTheme.bodySmall,
        ),
        Text(
          l10n.privacyPolicyUpdated(date),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// The pop-up's list of languages, as tags, with the one shown selected.
/// Closes with the tag chosen.
class _LanguageList extends StatelessWidget {
  const _LanguageList({required this.tags, required this.selected});

  final List<String> tags;
  final String selected;

  @override
  Widget build(BuildContext context) {
    final l10n = PrivacyPolicyLocalizations.of(context);
    final tokens = BgeTokens.of(context);

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tokens.spaceMd),
            child: BgeHeading(
              l10n.privacyPolicyChooseLanguage,
              headingLevel: 1,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          SizedBox(height: tokens.spaceSm),
          for (final tag in tags)
            BgeRowFocusRing(
              builder: (context, row) => ListTile(
                focusNode: row.focusNode,
                onFocusChange: row.onFocusChange,
                focusColor: row.focusColor,
                selected: tag == selected,
                title: Text(tag),
                // Decorative: the row's selected state says it.
                trailing: tag == selected
                    ? const ExcludeSemantics(child: Icon(Icons.check))
                    : null,
                onTap: row.onTap(() => Navigator.of(context).pop(tag)),
              ),
            ),
        ],
      ),
    );
  }
}
