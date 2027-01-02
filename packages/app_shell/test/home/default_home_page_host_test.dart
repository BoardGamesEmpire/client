import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui_tokens/ui_tokens.dart';

const List<String> _known = HomeSectionIds.defaultOrder;
final String _first = _known.first;

/// A server holding a default home page, which a save waits for [hold] to
/// reach and [refusal] keeps out.
class _Remote extends Fake implements HomeLayoutRemoteDataSource {
  VersionedHomeLayout? held;
  Completer<void>? hold;
  Exception? refusal;

  /// Every layout asked to be saved, refused ones included.
  final List<HomeLayout> saves = [];

  @override
  Future<VersionedHomeLayout?> fetchDefault() async => held;

  @override
  Future<VersionedHomeLayout> saveDefault(
    HomeLayout layout, {
    required int? baseVersion,
  }) async {
    saves.add(layout);
    await hold?.future;
    if (refusal case final refusal?) throw refusal;
    return held = VersionedHomeLayout(
      layout: layout,
      version: (held?.version ?? 0) + 1,
    );
  }
}

/// Holds the editor of the default home page while its page is open (#1371),
/// here over the page itself.
void main() {
  late _Remote remote;
  late int ownReads;

  /// What reading the admin's own home page throws, or null.
  Error? ownReadError;

  setUp(() {
    remote = _Remote();
    ownReads = 0;
    ownReadError = null;
  });

  Widget app(Widget home) => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: ShellLocalizations.localizationsDelegates,
    supportedLocales: ShellLocalizations.supportedLocales,
    home: home,
  );

  /// As a route builds it: anew each time, all but the remote.
  Widget host() => DefaultHomePageHost(
    remote: remote,
    confirmSession: () async => true,
    refreshOwn: () async {
      ownReads++;
      if (ownReadError case final error?) throw error;
    },
    builder: (context, editing) => HomeCustomizeScreen(
      audience: HomeCustomizeFor.everyone,
      editing: editing,
      known: _known,
      access: HomeSectionAccess(_known.toSet()),
      labelOf: (context, entry) => entry.id,
      hasSettings: (entry) => false,
      openSettings: (context, entry) async => null,
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(app(host()));
    await tester.pump();
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, HomeCustomizeButton button) async {
    await tester.tap(
      find.byKey(HomeCustomizeScreen.buttonKey(_first, button)),
    );
    await tester.pump();
    await tester.pump();
  }

  String status(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(HomeCustomizeScreen.statusKey)).data!;

  testWidgets('five quick presses are one save, of the last', (tester) async {
    await open(tester);
    for (final button in [
      HomeCustomizeButton.moveDown,
      HomeCustomizeButton.moveDown,
      HomeCustomizeButton.moveDown,
      HomeCustomizeButton.moveUp,
      HomeCustomizeButton.hide,
    ]) {
      await press(tester, button);
    }
    expect(remote.saves, isEmpty);

    await tester.pump(const Duration(seconds: 1));
    expect(remote.saves, [
      HomeLayout([
        HomeLayoutEntry(_known[1]),
        HomeLayoutEntry(_known[2]),
        HomeLayoutEntry(_first, hidden: true),
        HomeLayoutEntry(_known[3]),
      ]),
    ]);

    await leave(tester);
  });

  testWidgets('the page built again keeps a save that waits', (tester) async {
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);

    await tester.pumpWidget(app(host()));
    expect(
      find.byKey(
        HomeCustomizeScreen.buttonKey(_first, HomeCustomizeButton.add),
      ),
      findsOneWidget,
    );
    expect(remote.saves, isEmpty);

    await tester.pump(const Duration(seconds: 1));
    expect(remote.saves, hasLength(1));

    await leave(tester);
  });

  testWidgets("leaving sends what waits, and reads the admin's own home page "
      'once that has landed', (tester) async {
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);
    final hold = remote.hold = Completer<void>();

    await leave(tester);
    expect(remote.saves, hasLength(1));
    expect(ownReads, 0);

    hold.complete();
    await tester.pump();
    expect(ownReads, 1);
  });

  testWidgets("leaving reads the admin's own home page for a save that landed "
      'before', (tester) async {
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);
    await tester.pump(const Duration(seconds: 1));
    expect(ownReads, 0);

    await leave(tester);
    expect((remote.saves.length, ownReads), (1, 1));
  });

  testWidgets('leaving with nothing changed sends and reads nothing', (
    tester,
  ) async {
    await open(tester);
    await leave(tester);

    expect((remote.saves.length, ownReads), (0, 0));
  });

  testWidgets('hiding the app sends what waits at once, and the page goes '
      'on', (tester) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);

    // Another window in front says nothing of the app going.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(remote.saves, isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(remote.saves, hasLength(1));

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await press(tester, HomeCustomizeButton.add);
    await tester.pump(const Duration(seconds: 5));
    expect(remote.saves, hasLength(2));

    await leave(tester);
  });

  testWidgets("an error from reading the admin's own home page is not an "
      'uncaught one', (tester) async {
    ownReadError = StateError('the session is gone');
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);

    await leave(tester);
    expect(ownReads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a last save with no answer may be in, so the admin's own home "
      'page is read', (tester) async {
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);
    remote.refusal = const HomeLayoutTransientException('no connection');

    await leave(tester);
    expect((remote.saves.length, ownReads), (1, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a save that fails as the page is left reads nothing, and is '
      'not an uncaught error', (tester) async {
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);
    remote.refusal = const HomeLayoutPermanentException(
      'not allowed',
      statusCode: 403,
    );

    await leave(tester);
    expect((remote.saves.length, ownReads), (1, 0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a save the server refuses puts the rows back, and says so', (
    tester,
  ) async {
    remote.refusal = const HomeLayoutPermanentException(
      'not allowed',
      statusCode: 403,
    );
    await open(tester);
    await press(tester, HomeCustomizeButton.hide);
    expect(status(tester), '$_first hidden');

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(
        HomeCustomizeScreen.buttonKey(_first, HomeCustomizeButton.hide),
      ),
      findsOneWidget,
    );
    expect(status(tester), "That change wasn't saved.");

    await leave(tester);
    expect(ownReads, 0);
  });
}
