import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/create/parked_event_create.dart';
import 'package:flutter/material.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The way to the create form of a parked event create (#590): reads it once,
/// then shows what [builder] gives for it.
///
/// What [builder] gives is returned bare, as the create form brings its own
/// page. Until then, and where there is nothing to open, this is the page,
/// under the title the form will have: an event with nothing to change, as
/// one another tab sent or discarded, or one the server never refused, says it
/// isn't waiting, and a read that failed offers to try again.
///
/// [read] is called from `initState`, so a route that can show one parked
/// event and then another keys this on which.
class ParkedEventCreateScreen extends StatefulWidget {
  const ParkedEventCreateScreen({
    required this.read,
    required this.builder,
    super.key,
  });

  static const Key loadingKey = Key('parked_event_create.loading');
  static const Key goneKey = Key('parked_event_create.gone');
  static const Key retryKey = Key('parked_event_create.retry');

  /// Reads the parked create, or null where there is none to change (see
  /// `readParkedEventCreate`).
  final Future<ParkedEventCreate?> Function() read;

  /// The create form opened on what [read] answered.
  final Widget Function(BuildContext context, ParkedEventCreate parked) builder;

  @override
  State<ParkedEventCreateScreen> createState() =>
      _ParkedEventCreateScreenState();
}

class _ParkedEventCreateScreenState extends State<ParkedEventCreateScreen> {
  final BgeLogger _logger = BgeLogger('bge.events.create');

  late Future<ParkedEventCreate?> _parked;

  @override
  void initState() {
    super.initState();
    _parked = _read();
  }

  Future<ParkedEventCreate?> _read() async {
    try {
      return await widget.read();
    } on Object catch (error, stackTrace) {
      _logger.error(
        'Could not read the parked event create',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  void _retry() => setState(() {
    _parked = _read();
  });

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);

    return FutureBuilder<ParkedEventCreate?>(
      future: _parked,
      builder: (context, snapshot) {
        final reading = snapshot.connectionState != ConnectionState.done;
        // Kept while it is read again, so its button keeps the focus.
        if (snapshot.hasError) {
          return _page(
            l10n,
            BgeErrorState(
              icon: Icons.error_outline,
              title: l10n.eventParkedError,
              body: l10n.eventsDetailErrorBody,
              retryKey: ParkedEventCreateScreen.retryKey,
              retryLabel: l10n.eventsRefreshRetry,
              retryProgressLabel: l10n.eventsRefreshInProgress,
              retrying: reading,
              onRetry: _retry,
            ),
          );
        }
        if (reading) {
          return _page(
            l10n,
            BgeLoadingState(
              key: ParkedEventCreateScreen.loadingKey,
              label: l10n.eventParkedLoading,
            ),
          );
        }
        final parked = snapshot.data;
        if (parked == null) {
          return _page(
            l10n,
            BgeEmptyState(
              key: ParkedEventCreateScreen.goneKey,
              title: l10n.eventParkedGone,
            ),
          );
        }
        return widget.builder(context, parked);
      },
    );
  }

  Widget _page(EventsLocalizations l10n, Widget child) => BgePage(
    title: Text(l10n.eventCreateReopenedTitle),
    width: BgePageWidth.pane,
    centerVertically: true,
    child: child,
  );
}
