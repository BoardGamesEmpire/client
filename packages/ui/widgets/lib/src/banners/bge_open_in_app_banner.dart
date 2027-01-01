import 'package:flutter/material.dart';
import 'package:ui/src/banners/banner_action_layout.dart';
import 'package:ui/src/banners/banner_focus_ring.dart';
import 'package:ui/src/banners/bge_inline_banner.dart';
import 'package:ui/src/banners/unverified_session_banner.dart';
import 'package:ui/src/layout/fill_on_phones.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Offers the installed app to someone who opened a shared link in a
/// browser (#525).
///
/// Presentation only, as [UnverifiedSessionBanner] is, which it is modelled
/// on: the strings come as parameters, and so does [visible]. The host
/// decides when it shows, and takes the top window inset off the content
/// below while it does, since the banner's own [SafeArea] has used it.
///
/// It says the app opens "if it's installed" because a page can't tell. The
/// press hands the link to the browser, and nothing comes back either way,
/// so the banner stays until it is dismissed.
///
/// ## Accessibility
///
/// - The icon and the message are one node, a live region, so a screen
///   reader says the message once as the banner appears.
/// - Nothing here moves focus.
/// - Open and Dismiss are buttons of their own, outside the merged node, in
///   that order for Tab and for a screen reader. Each is at least 48dp
///   tall and wide.
/// - Each button's focus ring is the banner's foreground. The app's ring is
///   `primary`, which the container's colour was never solved against
///   (#644).
///
/// ## Layout
///
/// Open sits beside the message while the message keeps
/// [BgeInlineBanner.minMessageWidthEms] ems, and under it at the full width
/// otherwise, and on a phone ([BannerActionLayout]). Dismiss stays at the
/// end of the first line either way. One render object places the message
/// and Open in both arrangements, so a window that crosses from one to the
/// other only lays them out again, and Open keeps its focus.
class BgeOpenInAppBanner extends StatelessWidget {
  const BgeOpenInAppBanner({
    required this.visible,
    required this.message,
    required this.openLabel,
    required this.onOpen,
    required this.dismissLabel,
    required this.onDismiss,
    super.key,
  });

  /// Key on the button that opens the app.
  static const Key openKey = Key('open_in_app.open');

  /// Key on the button that dismisses the banner.
  static const Key dismissKey = Key('open_in_app.dismiss');

  /// Whether the banner is drawn. Hidden, it takes no room.
  final bool visible;

  /// What the banner says.
  final String message;

  /// The label of the button that opens the app.
  final String openLabel;

  /// Told the open button was pressed. The banner stays.
  final VoidCallback onOpen;

  /// The dismiss button's tooltip and name.
  final String dismissLabel;

  /// Told the dismiss button was pressed. Hiding the banner is the host's,
  /// through [visible].
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final foreground = theme.colorScheme.onTertiaryContainer;
    final bodyStyle = theme.textTheme.bodyMedium;
    final iconSize = tokens.spaceLg;
    const iconGap = BgeGap.sm(axis: Axis.horizontal);

    // MergeSemantics outside, the live region inside: the flag and the label
    // then land on one node. See [UnverifiedSessionBanner].
    final messageRow = MergeSemantics(
      child: Semantics(
        liveRegion: true,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.open_in_new, color: foreground, size: iconSize),
              iconGap,
              Expanded(
                child: Text(
                  message,
                  style: bodyStyle?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final open = TextButton(
      key: openKey,
      onPressed: onOpen,
      style: withBannerFocusRing(
        TextButton.styleFrom(
          foregroundColor: foreground,
          foregroundBuilder: centredButtonLabel,
        ),
        app: theme.textButtonTheme.style,
        placement: BgeButtonFocusRingPlacement.inside,
        color: foreground,
      ),
      child: Text(openLabel),
    );

    // Its own Material: the banner is hosted above the shell's navigator,
    // outside any route's Scaffold.
    return Material(
      color: theme.colorScheme.tertiaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: tokens.spaceMd,
            // Tighter at the end: the dismiss button's 48dp target already
            // gives most of the inset.
            end: tokens.spaceXs,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: BannerActionLayout(
                  message: messageRow,
                  action: open,
                  gap: tokens.spaceSm,
                  // The message slot holds the icon and its gap as well as
                  // the text, so the minimum counts them too, with the
                  // text's share in ems of the size it is drawn at.
                  minMessageWidth:
                      iconSize +
                      iconGap.extentOf(context) +
                      BgeInlineBanner.minMessageWidthEms *
                          MediaQuery.textScalerOf(context).scale(
                            bodyStyle?.fontSize ?? BgeTypography.bodyMedium,
                          ),
                  alwaysStacked:
                      BgeWindowClass.of(context) == BgeWindowClass.compact,
                ),
              ),
              IconButton(
                key: dismissKey,
                onPressed: onDismiss,
                tooltip: dismissLabel,
                style: withBannerFocusRing(
                  const ButtonStyle(),
                  app: theme.iconButtonTheme.style,
                  placement: BgeButtonFocusRingPlacement.outside,
                  color: foreground,
                ),
                // Named by the tooltip alone. A label on the icon as well
                // would be joined to it, and the name read twice.
                icon: Icon(Icons.close, color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
