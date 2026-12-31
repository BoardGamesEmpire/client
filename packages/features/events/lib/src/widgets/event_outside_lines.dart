import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/detail/outside_links.dart';
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// An event's or a date's venue: a link that searches for it in a maps app,
/// with Copy beside it (#526).
///
/// [venue] must have something in it. One that is itself a full web link is
/// that link instead ([EventLinkLine]). Copy copies it exactly as it is.
///
/// On an iPhone with Google Maps or Waze, a press asks which app to open
/// ([showMapsAppChoice]). A press while an earlier one is still being handled
/// does nothing, and one whose page has been left opens nothing. When nothing
/// opens, a SnackBar says so and points to Copy.
class EventVenueLine extends StatefulWidget {
  const EventVenueLine({required this.venue, this.style, super.key});

  final String venue;

  /// The words' style, which the link colours and underlines. Where null,
  /// the style of the text around it.
  final TextStyle? style;

  @override
  State<EventVenueLine> createState() => _EventVenueLineState();
}

class _EventVenueLineState extends State<EventVenueLine>
    with _OnePressAtATime<EventVenueLine> {
  void _press() => _handle(
    // Up to the launch this waits for nothing off iOS: a browser opens a new
    // tab only for a recent press.
    (isOnTop) async {
      final venue = widget.venue;
      MapsApp? app;
      if (asksForMapsApp()) {
        final apps = await mapsAppsToAskBetween();
        if (!mounted || !isOnTop()) return true;
        if (apps.isNotEmpty) {
          app = await showMapsAppChoice(context, apps);
          if (app == null || !isOnTop()) return true;
        }
      }
      return openVenueInMaps(venue, app: app, isStillWanted: isOnTop);
    },
    failedMessage: EventsLocalizations.of(context).eventsVenueOpenFailed,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    if (openableLinkOf(widget.venue) != null) {
      return EventLinkLine(url: widget.venue, style: widget.style);
    }
    return _OutsideLine(
      text: widget.venue,
      style: widget.style,
      openHint: l10n.eventsVenueOpenHint,
      onOpen: _press,
      copyLabel: l10n.eventsVenueCopy,
      copiedMessage: l10n.eventsVenueCopied,
      copyFailedMessage: l10n.eventsVenueCopyFailed,
    );
  }
}

/// An event's own link, which opens outside the app, with Copy beside it
/// (#526).
///
/// One the app won't open ([openableLinkOf]), as the server or an older
/// client may hold, is plain text, still with Copy.
///
/// A press while an earlier one is still being handled does nothing. When
/// nothing opens, a SnackBar says so and points to Copy.
class EventLinkLine extends StatefulWidget {
  const EventLinkLine({required this.url, this.style, super.key});

  final String url;

  /// The words' style, which the link colours and underlines. Where null,
  /// the style of the text around it.
  final TextStyle? style;

  @override
  State<EventLinkLine> createState() => _EventLinkLineState();
}

class _EventLinkLineState extends State<EventLinkLine>
    with _OnePressAtATime<EventLinkLine> {
  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final link = openableLinkOf(widget.url);
    return _OutsideLine(
      text: widget.url,
      style: widget.style,
      openHint: l10n.eventsLinkOpenHint,
      onOpen: link == null
          ? null
          : () => _handle(
              (_) => openOutside(link),
              failedMessage: l10n.eventsLinkOpenFailed,
            ),
      copyLabel: l10n.eventsLinkCopy,
      copiedMessage: l10n.eventsLinkCopied,
      copyFailedMessage: l10n.eventsLinkCopyFailed,
    );
  }
}

/// Handles one press of a link at a time, and lets go of one whose page has
/// been left.
mixin _OnePressAtATime<T extends StatefulWidget> on State<T> {
  bool _handling = false;

  /// Runs [open] for a press, unless an earlier one is still being handled,
  /// and says [failedMessage] where it answers that nothing opened. The link
  /// stays enabled throughout, so that it keeps focus.
  ///
  /// [open] is given a check to make after each wait, before it opens
  /// anything: whether the line's page is still the one on top. Being mounted
  /// isn't enough, since a page that was left stays mounted while it moves
  /// away, and what it opened would land over the page beneath.
  void _handle(
    Future<bool> Function(bool Function() isOnTop) open, {
    required String failedMessage,
  }) {
    if (_handling) return;
    _handling = true;
    unawaited(_run(open, failedMessage));
  }

  Future<void> _run(
    Future<bool> Function(bool Function() isOnTop) open,
    String failedMessage,
  ) async {
    // Read as the press starts: by the time it is needed the line may have
    // no context to read it from.
    final route = ModalRoute.of(context);
    try {
      final opened = await open(() => mounted && (route?.isCurrent ?? true));
      if (opened || !mounted || !(route?.isActive ?? true)) return;
      ScaffoldMessenger.of(context).replaceSnackBar(failedMessage);
    } finally {
      _handling = false;
    }
  }
}

/// A link that leaves the app, and Copy at the end of its line, since text
/// can't be selected on a touch platform (#322). Plain text where there is no
/// [onOpen].
class _OutsideLine extends StatelessWidget {
  const _OutsideLine({
    required this.text,
    required this.style,
    required this.openHint,
    required this.onOpen,
    required this.copyLabel,
    required this.copiedMessage,
    required this.copyFailedMessage,
  });

  final String text;
  final TextStyle? style;
  final String openHint;
  final VoidCallback? onOpen;
  final String copyLabel;
  final String copiedMessage;
  final String copyFailedMessage;

  @override
  Widget build(BuildContext context) {
    final onOpen = this.onOpen;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: onOpen == null
              // As tall as a link, so that one line of it is level with Copy.
              ? ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: BgeTokens.of(context).minTapTarget,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    heightFactor: 1,
                    child: Text(text, style: style),
                  ),
                )
              : BgeTextLink(
                  text: text,
                  style: style,
                  semanticsHint: openHint,
                  onOpen: onOpen,
                ),
        ),
        BgeCopyAction(
          text: text,
          copiedMessage: copiedMessage,
          failedMessage: copyFailedMessage,
          builder: (context, copy) => IconButton(
            tooltip: copyLabel,
            onPressed: copy,
            icon: const Icon(Icons.copy_outlined),
          ),
        ),
      ],
    );
  }
}

/// Asks which of [apps] to open a venue in, in the order given, and answers
/// with the one picked, or null for none.
///
/// A pop-up ([showBgePopup]), named by its heading.
Future<MapsApp?> showMapsAppChoice(BuildContext context, List<MapsApp> apps) =>
    showBgePopup<MapsApp>(
      context,
      semanticLabel: EventsLocalizations.of(context).eventsMapsChoiceTitle,
      builder: (_) => _MapsAppChoice(apps),
    );

class _MapsAppChoice extends StatelessWidget {
  const _MapsAppChoice(this.apps);

  final List<MapsApp> apps;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final tokens = BgeTokens.of(context);

    // Scrolls once the apps outgrow the screen, as in a short window at 200%
    // text.
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceLg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tokens.spaceLg),
            child: BgeHeading(
              l10n.eventsMapsChoiceTitle,
              headingLevel: 1,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const BgeGap.sm(),
          for (final app in apps)
            MergeSemantics(
              child: BgeRowFocusRing(
                builder: (context, row) => ListTile(
                  focusNode: row.focusNode,
                  onFocusChange: row.onFocusChange,
                  focusColor: row.focusColor,
                  title: Text(switch (app) {
                    MapsApp.apple => l10n.eventsMapsApple,
                    MapsApp.google => l10n.eventsMapsGoogle,
                    MapsApp.waze => l10n.eventsMapsWaze,
                  }),
                  onTap: row.onTap(() => Navigator.of(context).pop(app)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
