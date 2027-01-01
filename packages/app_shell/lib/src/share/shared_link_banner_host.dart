import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/share/server_share_links.dart';
import 'package:app_shell/src/share/shared_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart' show BgeOpenInAppBanner;

/// Hosts the banner that offers the installed app to someone who opened a
/// shared link in a browser (#525), above the auth shell's navigator, so it
/// shows over sign-in and over the page the link opens alike.
///
/// [arrivedBy] holds the page the browser was loaded at, while the banner
/// is wanted: the app decides when it goes, and a dismissal is one of those
/// times, told through [onDismiss]. The banner's button hands [onOpen] the
/// app's own link to that page on the server [identity] describes: the id
/// the server gives itself, not the one in the address the page was loaded
/// at, which anyone could have written.
///
/// Not in a browser on Windows, where the app doesn't take its links yet
/// (#787): the button would do nothing.
///
/// Like the unverified-session banner's host, which this one wraps, it
/// owns two things that must agree. The banner's own safe area uses the top
/// window inset while it shows, so the content below has that inset taken
/// off, and keeps it otherwise. And the content sits in a semantics
/// container of its own: every route's modal barrier drops the semantics of
/// what was painted before it, up to the nearest container, and without
/// one a screen reader would never reach the banner.
class SharedLinkBannerHost extends StatelessWidget {
  const SharedLinkBannerHost({
    required this.arrivedBy,
    required this.identity,
    required this.onOpen,
    required this.onDismiss,
    required this.child,
    super.key,
  });

  /// The page the browser was loaded at by a shared link, or null.
  final ValueListenable<SharedPage?> arrivedBy;

  /// The active server's identity, which the app's link is built from.
  final ServerIdentity identity;

  /// Told to open the app's link to the page. The banner stays, since
  /// nothing says whether the app opened.
  final void Function(Uri link) onOpen;

  /// Told the visitor dismissed the banner.
  final VoidCallback onDismiss;

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<SharedPage?>(
    valueListenable: arrivedBy,
    builder: (context, page, _) {
      final l10n = ShellLocalizations.of(context);
      final show =
          page != null && defaultTargetPlatform != TargetPlatform.windows;
      return Column(
        children: [
          BgeOpenInAppBanner(
            visible: show,
            message: l10n.shareOpenInAppMessage,
            openLabel: l10n.shareOpenInApp,
            onOpen: () {
              if (page != null) onOpen(ServerShareLinks(identity).app(page));
            },
            dismissLabel: l10n.shareOpenInAppDismiss,
            onDismiss: onDismiss,
          ),
          Expanded(
            // Always there, so showing or hiding the banner only switches
            // `removeTop` and never reshapes the tree above the routes.
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: MediaQuery.removePadding(
                context: context,
                removeTop: show,
                child: child,
              ),
            ),
          ),
        ],
      );
    },
  );
}
