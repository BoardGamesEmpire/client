import 'package:flutter/widgets.dart';

/// What a screen is handed so that it can offer to share a link to what it
/// shows (#525).
///
/// The screen knows only the id of its event or game. Where the link leads,
/// which server it names and how it reaches someone else are the shell's, so
/// a feature that offers Share learns nothing of routes or servers.
@immutable
final class BgeShareLink {
  const BgeShareLink({required this.opensSheet, required this.share});

  /// Whether [share] opens the system's share sheet. True: label the action
  /// "Share link". False: it copies the link, so label it "Copy link".
  final bool opensSheet;

  /// Shares the link to the page with the given id, and says how it went.
  ///
  /// The context is what the share sheet points at, and what the outcome is
  /// said under. It must outlive the menu the press came from, so pass the
  /// menu button's, never an item's. Never throws.
  final Future<void> Function(BuildContext context, String id) share;
}
