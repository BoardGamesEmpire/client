import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:interfaces/services.dart';
import 'package:share_plus/share_plus.dart';

/// The system's share sheet, by way of `share_plus` (#525).
///
/// Registered on iOS and Android only. The plugin runs on the desktops too,
/// but their sheets are little used, and a link is copied there instead.
///
/// `share` is the seam over the plugin, which cannot run in a test; the
/// default is the only code here that calls it.
class SharePlusLinkShareSheet implements LinkShareSheet {
  SharePlusLinkShareSheet({
    Future<ShareResult> Function(ShareParams params)? share,
  }) : _share = share ?? SharePlus.instance.share;

  final Future<ShareResult> Function(ShareParams params) _share;

  @override
  Future<LinkShareOutcome> share(Uri link, {ShareAnchor? anchor}) async {
    // An iPad shows the sheet as a popover, which has to point at something
    // with a size.
    final origin = anchor == null || anchor.width <= 0 || anchor.height <= 0
        ? null
        : Rect.fromLTWH(anchor.left, anchor.top, anchor.width, anchor.height);
    // A web address goes as a link, so the receiving app treats it as one.
    // The app's own link goes as text: an app that takes a link may turn
    // down one that isn't a web address.
    final isWeb = link.isScheme('https') || link.isScheme('http');
    final result = await _share(
      isWeb
          ? ShareParams(uri: link, sharePositionOrigin: origin)
          : ShareParams(text: link.toString(), sharePositionOrigin: origin),
    );
    return switch (result.status) {
      ShareResultStatus.success => LinkShareOutcome.shared,
      // Android reports the app that was chosen and nothing else. The sheet's
      // own Copy button names no app, so a link that was copied comes back
      // as dismissed too.
      ShareResultStatus.dismissed
          when defaultTargetPlatform == TargetPlatform.android =>
        LinkShareOutcome.unknown,
      ShareResultStatus.dismissed => LinkShareOutcome.dismissed,
      ShareResultStatus.unavailable => LinkShareOutcome.unknown,
    };
  }
}
