import 'dart:async';

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/share/server_share_links.dart';
import 'package:app_shell/src/share/shared_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';

/// Shares a link to one of a server's pages, or copies it, and says how that
/// went (#525).
///
/// Which link, and how it leaves, depend on what the platform registered:
///
/// - With a [probe], the `https` link is asked for first. A server that
///   answers without a page runs no web client, so the `bge://` link goes out
///   in its place, with a word that it opens only in the app. No answer, or a
///   failing server, says nothing either way, and the `https` link goes out.
///   So does one whose issuer is `localhost`, with a word that it opens on
///   no other device.
/// - With a [sheet], the link goes to the system's share sheet. Without one
///   it is copied.
///
/// The web client registers neither: its own address is proof that the page
/// is served, and a browser's share sheet is a poor one.
///
/// One sharer lasts as long as the app, so that a server found to serve
/// pages isn't asked again.
class LinkSharer {
  LinkSharer({this.probe, this.sheet, BgeLogger? logger})
    : _logger = logger ?? BgeLogger('bge.shell.share');

  /// Null where the check is skipped.
  final WebPageProbe? probe;

  /// Null where a link is copied.
  final LinkShareSheet? sheet;

  final BgeLogger _logger;

  /// Whether a share opens the system's sheet. False: it copies the link.
  bool get opensSheet => sheet != null;

  /// The addresses that answered with a page: each an issuer's base, as
  /// [ServerShareLinks.webBase] writes it.
  ///
  /// Only a page is remembered. A server without its web client may gain
  /// one, and no answer is no answer about the next press.
  final Set<String> _servesPages = {};

  /// The press whose share is under way.
  ///
  /// A press is ignored while another's page is still on screen and waiting,
  /// so two presses don't open two sheets. Once that page has gone, or has
  /// another over it, the next press takes its place, and the first shares
  /// and says nothing more.
  _Press? _underWay;

  /// Shares the link to [page] on the server [identity] describes, and says
  /// how it went in a SnackBar.
  ///
  /// [context] is what was pressed: the share sheet points at it, and once
  /// it has gone, or its page has another over it, nothing more is shared or
  /// said. It must outlive the menu the press came from. Never throws.
  Future<void> share(
    BuildContext context,
    ServerIdentity identity,
    SharedPage page,
  ) async {
    if (_underWay?.onScreen ?? false) return;
    final press = _Press(context);
    _underWay = press;
    try {
      await _share(press, identity, page);
    } on Object catch (error) {
      // The type alone: the error's text can hold the link.
      _logger.warn('Sharing a link failed: ${error.runtimeType}');
    } finally {
      // Cleared whatever happened. This object outlives every screen, so a
      // press left behind could silence Share for the rest of the run.
      if (identical(_underWay, press)) _underWay = null;
    }
  }

  Future<void> _share(
    _Press press,
    ServerIdentity identity,
    SharedPage page,
  ) async {
    final context = press.context;
    // Everything the context gives is read now. After an await it may be
    // gone, and on the web nothing may be awaited before the copy: a browser
    // may refuse one that isn't part of the press.
    final l10n = ShellLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final anchor = _anchorOf(context);
    final links = ServerShareLinks(identity);

    // Whether the user is still where they pressed, and hasn't pressed Share
    // on another page since.
    bool wanted() => press.onScreen && identical(_underWay, press);

    void say(String message) {
      if (!wanted() || messenger == null || !messenger.mounted) return;
      messenger.replaceSnackBar(message);
    }

    // No web link can be built from this server's issuer, so only the app's
    // link is left, and there is nothing to ask.
    final web = links.web(page);
    final base = links.webBase;
    var link = web ?? links.app(page);
    var reach = web == null
        ? _Reach.appOnly
        : links.loopbackOnly
        ? _Reach.noOtherDevice
        : _Reach.anyone;
    final probe = this.probe;
    if (web != null &&
        base != null &&
        probe != null &&
        !_servesPages.contains(base)) {
      switch (await _ask(probe, web)) {
        case WebPageAnswer.page:
          _servesPages.add(base);
        case WebPageAnswer.noPage:
          // Also where the issuer is `localhost`: the app finds the server by
          // its id, so this link does open on another device that has it.
          link = links.app(page);
          reach = _Reach.appOnly;
        case WebPageAnswer.unknown:
          break;
      }
      // The page was left, or covered, while the server was asked. A sheet
      // or a message now would land on whatever took its place.
      if (!wanted()) return;
    }

    final sheet = this.sheet;
    if (sheet == null) {
      final copied = await _copy(link);
      say(switch ((copied, reach)) {
        (false, _) => l10n.shareLinkCopyFailed,
        (true, _Reach.anyone) => l10n.shareLinkCopied,
        (true, _Reach.appOnly) => l10n.shareLinkCopiedAppOnly,
        (true, _Reach.noOtherDevice) => l10n.shareLinkCopiedNoOtherDevice,
      });
      return;
    }

    final LinkShareOutcome outcome;
    try {
      outcome = await sheet.share(link, anchor: anchor);
    } on Object catch (error) {
      _logger.warn('The share sheet failed: ${error.runtimeType}');
      // Left or covered while the sheet was up: a copy now would replace what
      // is on the clipboard without a word.
      if (!wanted()) return;
      final copied = await _copy(link);
      say(switch ((copied, reach)) {
        (false, _) => l10n.shareLinkFailed,
        (true, _Reach.anyone) => l10n.shareLinkSheetFailedCopied,
        (true, _Reach.appOnly) => l10n.shareLinkSheetFailedCopiedAppOnly,
        (true, _Reach.noOtherDevice) =>
          l10n.shareLinkSheetFailedCopiedNoOtherDevice,
      });
      return;
    }
    // Said after the sheet, which would have covered it, and not when the
    // sheet was closed without sending anything.
    if (outcome == LinkShareOutcome.dismissed) return;
    switch (reach) {
      case _Reach.anyone:
        break;
      case _Reach.appOnly:
        say(l10n.shareLinkAppOnly);
      case _Reach.noOtherDevice:
        say(l10n.shareLinkNoOtherDevice);
    }
  }

  /// [probe]'s answer for [address]. The contract says it never throws; one
  /// that does has said nothing either way.
  Future<WebPageAnswer> _ask(WebPageProbe probe, Uri address) async {
    try {
      return await probe.ask(address);
    } on Object catch (error) {
      _logger.warn('The web page check failed: ${error.runtimeType}');
      return WebPageAnswer.unknown;
    }
  }

  /// Puts [link] on the clipboard, and says whether that worked.
  Future<bool> _copy(Uri link) async {
    try {
      await Clipboard.setData(ClipboardData(text: link.toString()));
      return true;
    } on Object catch (error) {
      _logger.warn('Copying a link failed: ${error.runtimeType}');
      return false;
    }
  }

  /// Where [context]'s widget is on screen, for a share sheet that shows as
  /// a popover. Null when it isn't laid out.
  static ShareAnchor? _anchorOf(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero);
    return (
      left: origin.dx,
      top: origin.dy,
      width: box.size.width,
      height: box.size.height,
    );
  }
}

/// One press of Share, on what [context] is.
class _Press {
  _Press(this.context);

  final BuildContext context;

  /// Whether what was pressed is still there, on the page that shows. A page
  /// with a page or a dialog over it stays mounted, so being there isn't
  /// enough.
  bool get onScreen => context.mounted && !anyRouteOver(context);
}

/// Where the link that goes out can be opened, which decides what is said.
enum _Reach {
  /// Anywhere.
  anyone,

  /// Only in the app: the server has no web page to open.
  appOnly,

  /// On no device but the server's own: see [ServerShareLinks.loopbackOnly].
  noOtherDevice,
}
