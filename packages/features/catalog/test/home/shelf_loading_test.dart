import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/home/shelf_loading.dart';

void main() {
  const first = Key('first');
  const second = Key('second');
  const third = Key('third');

  Widget app(Widget body) => MaterialApp(
    localizationsDelegates: GameCatalogLocalizations.localizationsDelegates,
    supportedLocales: GameCatalogLocalizations.supportedLocales,
    home: Scaffold(body: body),
  );

  /// A spinner for each of [shelves], in a column, in a scope unless [scoped]
  /// is false.
  Widget page(List<Key> shelves, {bool scoped = true}) {
    final column = Column(
      children: [for (final key in shelves) ShelfLoading(key: key)],
    );
    return app(scoped ? ShelfLoadingScope(child: column) : column);
  }

  /// As [page], with each spinner the one child of a place that stays, as a
  /// section's is: a new key replaces the spinner where it stands.
  Widget places(List<Key> shelves) => app(
    ShelfLoadingScope(
      child: Column(
        children: [
          for (final key in shelves) SizedBox(child: ShelfLoading(key: key)),
        ],
      ),
    ),
  );

  /// Whether the spinner keyed [key] is announced.
  bool isLive(WidgetTester tester, Key key) {
    final node = tester.getSemantics(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(CircularProgressIndicator),
        matchRoot: true,
      ),
    );
    expect(node.label, 'Loading games\u{2026}');
    return node.getSemanticsData().flagsCollection.isLiveRegion;
  }

  testWidgets('in a scope, only the first shelf loading is announced', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(page([first, second]));

    expect(isLive(tester, first), isTrue);
    expect(isLive(tester, second), isFalse);
    handle.dispose();
  });

  testWidgets('the second stays quiet when the first leaves before it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(page([first, second]));

    await tester.pumpWidget(page([second]));

    expect(isLive(tester, second), isFalse);
    handle.dispose();
  });

  testWidgets('one that joins while the announced one loads is quiet', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(page([first]));

    await tester.pumpWidget(page([first, third]));

    expect(isLive(tester, third), isFalse);
    handle.dispose();
  });

  testWidgets('one that joins after the announced one has gone is announced, '
      'though a quiet one still loads', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(page([first, second]));
    await tester.pumpWidget(page([second]));

    await tester.pumpWidget(page([second, third]));

    expect(isLive(tester, third), isTrue);
    expect(isLive(tester, second), isFalse);
    handle.dispose();
  });

  testWidgets('one replaced while still loading is announced in its place', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(places([first]));

    await tester.pumpWidget(places([third]));

    expect(isLive(tester, third), isTrue);
    handle.dispose();
  });

  testWidgets('and so is one replaced beside a quiet one, which stays quiet', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(places([first, second]));

    await tester.pumpWidget(places([third, second]));

    expect(isLive(tester, third), isTrue);
    expect(isLive(tester, second), isFalse);
    handle.dispose();
  });

  testWidgets('one moved while loading still speaks for the page', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final moved = GlobalKey();
    Widget at({required bool inside, bool joined = false}) {
      final shelf = ShelfLoading(key: moved);
      return app(
        ShelfLoadingScope(
          child: Column(
            children: [
              if (inside) SizedBox(child: shelf) else shelf,
              if (joined) const ShelfLoading(key: third),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(at(inside: false));
    await tester.pumpWidget(at(inside: true));
    await tester.pumpWidget(at(inside: true, joined: true));

    expect(isLive(tester, moved), isTrue);
    expect(isLive(tester, third), isFalse);
    handle.dispose();
  });

  testWidgets(
    'one moved while loading is quiet where another took its place on '
    'the way',
    (tester) async {
      final handle = tester.ensureSemantics();
      final moved = GlobalKey();
      Widget at({required bool below}) {
        final shelf = ShelfLoading(key: moved);
        return app(
          ShelfLoadingScope(
            child: Column(
              children: [
                // Built first, so the shelf has left before its new place is.
                SizedBox(child: below ? null : shelf),
                Column(
                  children: [
                    if (below) ...[const ShelfLoading(key: third), shelf],
                  ],
                ),
              ],
            ),
          ),
        );
      }

      await tester.pumpWidget(at(below: false));
      expect(isLive(tester, moved), isTrue);
      await tester.pumpWidget(at(below: true));

      expect(isLive(tester, third), isTrue);
      expect(isLive(tester, moved), isFalse);
      handle.dispose();
    },
  );

  testWidgets('once every one has gone, the next is announced', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(page([first, second]));
    await tester.pumpWidget(page([]));

    await tester.pumpWidget(page([third]));

    expect(isLive(tester, third), isTrue);
    handle.dispose();
  });

  testWidgets('with no scope, each is announced', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(page([first, second], scoped: false));

    expect(isLive(tester, first), isTrue);
    expect(isLive(tester, second), isTrue);
    handle.dispose();
  });
}
