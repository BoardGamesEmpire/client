import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _title = 'Change event';
const _loading = 'Loading event…';
const _gone =
    "This event isn't waiting any more. It may have been sent or discarded.";
const _error = "Couldn't read this event.";

const _parked = ParkedEventCreate(
  syncQueueId: 'q1',
  localId: 'ev_local_1',
  draft: EventDraft(title: 'Game night'),
  refusal: SyncRefusal(status: 400),
);

const _formKey = Key('parked_event_create_test.form');

/// The page that reads a parked event create and opens the form on it
/// (#590). The form is the caller's, so a marker stands for it here.
void main() {
  /// Each read, held until the test answers it.
  late List<Completer<ParkedEventCreate?>> reads;

  setUp(() => reads = []);

  Future<ParkedEventCreate?> read() {
    final held = Completer<ParkedEventCreate?>();
    reads.add(held);
    return held.future;
  }

  /// The page, pushed above another as the shell pushes it, so that it has a
  /// way back.
  Widget harness(ThemeData theme) => MaterialApp(
    theme: theme,
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => ParkedEventCreateScreen(
                read: read,
                builder: (_, parked) => Scaffold(
                  key: _formKey,
                  body: Text(parked.draft.title),
                ),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    // Not a settle: the loading spinner never does.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(harness(BgeTheme.light()));
    await open(tester);
  }

  /// The loading state's name, which is announced and never drawn.
  Finder loading() => find.byWidgetPredicate(
    (widget) => widget is BgeLoadingState && widget.label == _loading,
  );

  testWidgets('reads once, saying so, then shows the form it is given', (
    tester,
  ) async {
    await show(tester);

    expect(loading(), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    reads.single.complete(_parked);
    await tester.pumpAndSettle();

    expect(find.byKey(_formKey), findsOneWidget);
    expect(find.text('Game night'), findsOneWidget);
    // The form brings its own page: this one adds none around it.
    expect(find.byType(BgePage), findsNothing);
    expect(reads, hasLength(1));
  });

  testWidgets('one no longer waiting says so, with a way back', (tester) async {
    await show(tester);

    reads.single.complete(null);
    await tester.pumpAndSettle();

    expect(find.text(_gone), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.byKey(_formKey), findsNothing);
  });

  testWidgets('one that cannot be read says so, and can be tried again', (
    tester,
  ) async {
    await show(tester);

    reads.single.completeError(StateError('database locked'));
    await tester.pumpAndSettle();

    expect(find.text(_error), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    // What the error says of the queue is not shown.
    expect(find.textContaining('database locked'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(reads, hasLength(2));
    // The button is where it was while the read is out.
    expect(find.text(_error), findsOneWidget);

    reads.last.complete(_parked);
    await tester.pumpAndSettle();

    expect(find.byKey(_formKey), findsOneWidget);
  });

  group('accessibility audit', () {
    Future<void> gone(WidgetTester tester) async {
      await open(tester);
      reads.single.complete(null);
      await tester.pumpAndSettle();
      expect(find.text(_gone), findsOneWidget);
    }

    Future<void> failed(WidgetTester tester) async {
      await open(tester);
      reads.single.completeError(StateError('database locked'));
      await tester.pumpAndSettle();
      expect(find.text(_error), findsOneWidget);
    }

    auditScreen(
      'loading',
      build: harness,
      arrange: (tester) async {
        await open(tester);
        expect(loading(), findsOneWidget);
      },
      settle: false,
    );

    auditScreen('gone', build: harness, arrange: gone);

    auditScreen('error', build: harness, arrange: failed);
  });
}
