import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/images.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/src/widgets/game_detail_platforms.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/catalog_app.dart';
import '../support/fake_games_remote.dart';

void main() {
  // The header tests measure the title in its own face; see #735.
  setUpAll(loadDisplayFont);

  late FakeGamesRemote remote;
  late List<Uri> opened;

  setUp(() {
    remote = FakeGamesRemote();
    opened = [];
  });

  final catan = Game(
    id: 'g_catan',
    title: 'Catan',
    subtitle: 'Trade, build, settle',
    description:
        'Settle **the island**. See [the rules](https://example.com/rules).',
    publishYear: 1995,
    minPlayers: 3,
    maxPlayers: 4,
    // One playing time is a range whose two ends are equal.
    minPlayTime: 90,
    maxPlayTime: 90,
    minAge: 10,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
  final tabletop = PlatformGame(
    id: 'pg_1',
    gameId: 'g_catan',
    platformId: 'plat_tabletop',
    platformName: 'Tabletop',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );

  Future<void> show(
    WidgetTester tester, {
    String gameId = 'g_catan',
    FakeGamesCache? cache,
    GameDetailCollection? collection,
    ThemeData? theme,
    TransitionBuilder? builder,
    CallerAccessRepository? access,
    String? userId,
    String? Function()? readUserId,
    Future<void> Function(String gameId)? onEdit,
    Stream<String>? edited,
    BgeShareLink? shareLink,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      catalogApp(
        GameDetailScreen(
          gameId: gameId,
          remote: remote,
          cache: cache,
          collection: collection,
          access: access,
          userId: readUserId ?? () => userId,
          onEdit: onEdit,
          edited: edited,
          shareLink: shareLink,
          openLink: (uri) async => opened.add(uri),
        ),
        theme: theme,
        builder: builder,
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  /// The rows of the facts list, each as it is drawn.
  List<String> factRows(WidgetTester tester) => [
    for (final row in tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(GameDetailScreen.factsKey),
        matching: find.byType(RichText),
      ),
    ))
      row.text.toPlainText(),
  ];

  testWidgets("shows the game's facts", (tester) async {
    remote.onFetchGame = (_) async =>
        (game: catan, platformGames: const <PlatformGame>[]);

    await show(tester);

    expect(find.text('Trade, build, settle'), findsOneWidget);
    expect(find.byKey(GameDetailScreen.factsKey), findsOneWidget);
    expect(factRows(tester), [
      'Type Base game',
      'Published 1995',
      'Players 3–4',
      'Play time 1 hr 30 min',
      'Age 10+',
    ]);
  });

  testWidgets('a game the server has typed says its game type first (#1138)', (
    tester,
  ) async {
    remote.onFetchGame = (_) async => (
      game: catan.copyWith(gameType: GameType.boardGame),
      platformGames: const <PlatformGame>[],
    );

    await show(tester);

    expect(factRows(tester).take(2), [
      'Game type Board game',
      'Type Base game',
    ]);
  });

  testWidgets('a screen reader reads each fact as its label, then its value', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    remote.onFetchGame = (_) async =>
        (game: catan, platformGames: const <PlatformGame>[]);

    await show(tester);

    expect(find.bySemanticsLabel('Players, 3 to 4'), findsOneWidget);
    expect(find.bySemanticsLabel('Age, 10 and up'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the app bar names the game at level 1, and the title over its '
      'facts is level 2 (#1101)', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: const <PlatformGame>[]);

      await show(tester);

      headingNode(tester, 'Catan', level: 1);
      headingNode(tester, 'Catan', level: 2);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('facts wrap at 200% text in a 320dp window', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final expansion = Game(
      id: 'g_exp',
      title: 'Seafarers',
      contentType: ContentType.standaloneExpansion,
      minPlayTime: 45,
      maxPlayTime: 90,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    remote.onFetchGame = (_) async =>
        (game: expansion, platformGames: const <PlatformGame>[]);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 640),
          textScaler: TextScaler.linear(2),
        ),
        child: catalogApp(
          GameDetailScreen(
            gameId: 'g_exp',
            remote: remote,
            openLink: (uri) async => opened.add(uri),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(factRows(tester), [
      'Type Standalone expansion',
      'Play time 45 min–1 hr 30 min',
    ]);
    final rows = find.descendant(
      of: find.byKey(GameDetailScreen.factsKey),
      matching: find.byType(RichText),
    );
    // The scaler reached the facts, and the long row wrapped within its row.
    for (final row in tester.widgetList<RichText>(rows)) {
      expect(row.textScaler.scale(10), 20);
    }
    final playTime = tester.renderObject<RenderParagraph>(rows.at(1));
    final lines = {
      for (final box in playTime.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 28),
      ))
        box.top,
    };
    expect(lines.length, greaterThan(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets("reads an imported game's play time from its range", (
    tester,
  ) async {
    // What the server's import writes: a minimum and a maximum, in minutes.
    final imported = Game(
      id: 'g_brass',
      title: 'Brass',
      minPlayTime: 60,
      maxPlayTime: 120,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    remote.onFetchGame = (_) async =>
        (game: imported, platformGames: const <PlatformGame>[]);

    await show(tester, gameId: 'g_brass');

    expect(factRows(tester), ['Type Base game', 'Play time 1–2 hr']);
  });

  for (final (bound, game, facts) in [
    (
      'a lone minimum',
      (minPlayTime: 30, maxPlayTime: null),
      'Play time 30 min+',
    ),
    (
      'a lone maximum',
      (minPlayTime: null, maxPlayTime: 120),
      'Play time Up to 2 hr',
    ),
  ]) {
    testWidgets('reads $bound as a bound, not as the playing time', (
      tester,
    ) async {
      final bounded = Game(
        id: 'g_bounded',
        title: 'Bounded',
        minPlayTime: game.minPlayTime,
        maxPlayTime: game.maxPlayTime,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      remote.onFetchGame = (_) async =>
          (game: bounded, platformGames: const <PlatformGame>[]);

      await show(tester, gameId: 'g_bounded');

      expect(factRows(tester).last, facts);
    });
  }

  testWidgets('renders the description as Markdown, not as its source', (
    tester,
  ) async {
    remote.onFetchGame = (_) async =>
        (game: catan, platformGames: const <PlatformGame>[]);

    await show(tester);

    expect(find.textContaining('**'), findsNothing);
    expect(
      find.textContaining('the island', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('opens a web link outside the app', (tester) async {
    remote.onFetchGame = (_) async =>
        (game: catan, platformGames: const <PlatformGame>[]);

    await show(tester);
    await tester.tap(find.textContaining('the rules'));

    expect(opened, [Uri.parse('https://example.com/rules')]);
  });

  testWidgets('rebuilt in place for another game, reads that game', (
    tester,
  ) async {
    remote.onFetchGame = (id) async => (
      game: game(id, title: 'Title of $id'),
      platformGames: const <PlatformGame>[],
    );

    await show(tester, gameId: 'g_a');
    // The same widget position with a new id, as go_router does for a `go`
    // from one game's location to another's.
    await show(tester, gameId: 'g_b');

    expect(find.text('Title of g_b'), findsWidgets);
    expect(find.text('Title of g_a'), findsNothing);
  });

  testWidgets('when the server fails, shows the saved copy under a banner', (
    tester,
  ) async {
    remote.onFetchGame = (_) async => throw unreachable();

    await show(tester, cache: FakeGamesCache([catan]));

    expect(find.byKey(GameDetailScreen.fromCacheBannerKey), findsOneWidget);
    expect(find.text('Trade, build, settle'), findsOneWidget);
  });

  testWidgets('a game that is not there is unavailable', (tester) async {
    remote.onFetchGame = (_) async => throw const GameNotFoundException('404');

    await show(tester);

    expect(find.byKey(GameDetailScreen.unavailableKey), findsOneWidget);
  });

  group('a game found gone', () {
    /// Opens the detail over a page beneath it, as the list opens it, and
    /// collects the games it says are gone.
    Future<List<String>> open(WidgetTester tester) async {
      final gone = <String>[];
      await tester.pumpWidget(
        catalogApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => GameDetailScreen(
                    gameId: 'g_catan',
                    remote: remote,
                    onGone: gone.add,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return gone;
    }

    testWidgets('is said to be gone as soon as the server says so', (
      tester,
    ) async {
      remote.onFetchGame = (_) async =>
          throw const GameNotFoundException('404');

      final gone = await open(tester);

      expect(find.byKey(GameDetailScreen.unavailableKey), findsOneWidget);
      expect(gone, ['g_catan']);
    });

    testWidgets('is left as any page is, the back swipe included', (
      tester,
    ) async {
      remote.onFetchGame = (_) async =>
          throw const GamesForbiddenException('403');

      await open(tester);
      final route = ModalRoute.of(
        tester.element(find.byKey(GameDetailScreen.unavailableKey)),
      )!;
      expect(route.popGestureEnabled, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GameDetailScreen), findsNothing);
    });

    testWidgets('is not said of a game that is there', (tester) async {
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: const <PlatformGame>[]);

      expect(await open(tester), isEmpty);
    });
  });

  testWidgets('with nothing saved, a failure is an error with a retry', (
    tester,
  ) async {
    remote.onFetchGame = (_) async => throw unreachable();

    await show(tester, cache: FakeGamesCache());
    expect(find.byKey(GameDetailScreen.errorKey), findsOneWidget);

    remote.onFetchGame = (_) async =>
        (game: catan, platformGames: const <PlatformGame>[]);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.text('Trade, build, settle'), findsOneWidget);
  });

  group('under the selection region (#338)', () {
    final prose = catan.copyWith(
      description: 'Settle the island. [Rules](https://example.com/rules)',
    );

    Future<void> showUnderRegion(WidgetTester tester) async {
      remote.onFetchGame = (_) async =>
          (game: prose, platformGames: const <PlatformGame>[]);
      useViewSize(tester, const Size(1280, 800));
      await show(
        tester,
        theme: pointerPlatformTheme(),
        builder: underSelectionRegion,
      );
    }

    /// The description paragraph's rich text.
    Finder paragraph() =>
        find.textContaining('Settle the island.', findRichText: true);

    testWidgets('the region is installed', (tester) async {
      await showUnderRegion(tester);

      expect(find.byType(SelectableRegion), findsOneWidget);
    });

    testWidgets('a drag over the description selects it, and copy lifts the '
        'text', (tester) async {
      final copies = captureClipboardCopies();
      await showUnderRegion(tester);

      final rect = tester.getRect(paragraph());
      await mouseDrag(
        tester,
        rect.centerLeft + const Offset(1, 0),
        rect.centerRight - const Offset(1, 0),
      );
      await sendCopyShortcut(tester);

      expect(copies, hasLength(1));
      expect(copies.single, isNotEmpty);
      expect('Settle the island. Rules', contains(copies.single));
      expect(
        copies.single,
        contains('the island'),
        reason: 'the drag reached across the prose',
      );
    });

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets('a real ${kind.name} tap on a description link still opens '
          'it', (tester) async {
        await showUnderRegion(tester);

        final range = find.textRange.ofSubstring('Rules').evaluate().single;
        final box = range.renderObject
            .getBoxesForSelection(
              TextSelection(
                baseOffset: range.textRange.start,
                extentOffset: range.textRange.end,
              ),
            )
            .first;
        await tester.tapAt(
          range.renderObject.localToGlobal(box.toRect().center),
          kind: kind,
        );
        await tester.pump();

        expect(opened, [Uri.parse('https://example.com/rules')]);
      });
    }
  });

  group('GameDescription', () {
    Future<void> describe(WidgetTester tester, String markdown) =>
        tester.pumpWidget(
          catalogApp(
            Scaffold(
              body: GameDescription(markdown: markdown, onOpenLink: opened.add),
            ),
          ),
        );

    String rendered(WidgetTester tester) => find
        .byType(RichText)
        .evaluate()
        .map((e) => (e.widget as RichText).text.toPlainText())
        .join('\n');

    testWidgets('never renders raw HTML', (tester) async {
      await describe(
        tester,
        'Before <b>bold</b> <script>alert(1)</script> after.\n\n'
        '<div onclick="x">a block</div>\n\n'
        'Tail.',
      );

      // Inline tags are text; a block of HTML is not drawn at all.
      expect(
        rendered(tester),
        'Before <b>bold</b> <script>alert(1)</script> after.\nTail.',
      );
    });

    testWidgets('passes on http, https and mailto links, and no others', (
      tester,
    ) async {
      await describe(
        tester,
        '[a](http://example.com) [b](https://example.com) '
        '[c](mailto:a@example.com) [d](javascript:alert(1)) '
        '[e](file:///etc/passwd)',
      );

      for (final text in ['a', 'b', 'c']) {
        await tester.tap(find.text(text));
      }
      // The other two are plain text beside them.
      expect(find.textContaining('d e'), findsOneWidget);

      expect(opened, [
        Uri.parse('http://example.com'),
        Uri.parse('https://example.com'),
        Uri.parse('mailto:a@example.com'),
      ]);
    });

    testWidgets('shows an image it may not fetch as its description', (
      tester,
    ) async {
      await describe(tester, '![The box](ftp://example.com/box.png)');

      expect(find.text('Image: The box'), findsOneWidget);
    });

    group('an image', () {
      /// Waits for the image to decode, and returns the size it decoded at.
      Future<Size> decoded(WidgetTester tester) async {
        final raw = find.byType(RawImage);
        for (var i = 0; i < 40; i++) {
          final image = raw.evaluate().isEmpty
              ? null
              : tester.widget<RawImage>(raw).image;
          if (image != null) {
            return Size(image.width.toDouble(), image.height.toDouble());
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        fail('no image decoded');
      }

      /// Serves a [width] x [height] PNG to a description of it, and
      /// returns the size it decoded at.
      Future<Size> decodedSize(
        WidgetTester tester, {
        required int width,
        required int height,
      }) async {
        final png = (await tester.runAsync(() => solidPng(width, height)))!;
        return servingImages(png, () async {
          await describe(tester, '![](https://example.com/box.png)');
          return decoded(tester);
        });
      }

      testWidgets("is held to the display's width, keeping its shape", (
        tester,
      ) async {
        final display = tester.view.display.size.width;

        expect(
          await decodedSize(tester, width: (display * 2).toInt(), height: 100),
          Size(display, 50),
        );
      });

      testWidgets('smaller than that, is decoded as sent', (tester) async {
        expect(
          await decodedSize(tester, width: 40, height: 20),
          const Size(40, 20),
        );
      });

      testWidgets('is fetched once, however the window is resized', (
        tester,
      ) async {
        addTearDown(tester.view.reset);
        final png = (await tester.runAsync(() => solidPng(3000, 1500)))!;
        await servingImages(png, () async {
          final host = debugNetworkImageHttpClientProvider!;
          var fetches = 0;
          debugNetworkImageHttpClientProvider = () {
            fetches++;
            return host();
          };
          await describe(tester, '![](https://example.com/box.png)');
          await decoded(tester);

          for (final width in [810.0, 820.0, 830.0]) {
            tester.view.physicalSize = Size(width, 600);
            await tester.pump();
            await decoded(tester);
          }

          expect(fetches, 1);
        });
      });
    });
  });

  group('the platforms and the collection (#708)', () {
    final steam = PlatformGame(
      id: 'pg_2',
      gameId: 'g_catan',
      platformId: 'plat_steam',
      platformName: 'Steam',
      thumbnail: 'https://example.com/steam.png',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final nintendoSwitch = PlatformGame(
      id: 'pg_3',
      gameId: 'g_catan',
      platformId: 'plat_switch',
      platformName: 'Nintendo Switch 2',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

    GameCollection entry(String platformGameId, GameMedium medium) =>
        GameCollection(
          id: 'e_${platformGameId}_${medium.name}',
          userId: 'u_1',
          platformGameId: platformGameId,
          medium: medium,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );

    const ownedSpoken = 'Tabletop, in your collection, opens it there';
    const notOwnedSpoken = 'Steam, not in your collection, add';

    late List<({List<CollectionAddOption> options, String? platformGameId})>
    adds;
    late List<List<GameCollectionListItem>> openedOwned;
    late List<Set<String>> watched;

    setUp(() {
      adds = [];
      openedOwned = [];
      watched = [];
    });

    /// A collection whose ownership is [owned]'s stream, recording what the
    /// page asks of it.
    GameDetailCollection collectionOf(
      Stream<List<GameCollection>> Function() owned,
    ) => GameDetailCollection(
      watchOwned: (ids) {
        watched.add(ids);
        return owned();
      },
      onAdd: (context, game, options, {platformGameId}) {
        expect(game.id, 'g_catan');
        adds.add((options: options, platformGameId: platformGameId));
      },
      onOpenOwned: (context, items) => openedOwned.add(items),
    );

    /// The page for Catan on [platforms], owning [entries].
    Future<void> showOwning(
      WidgetTester tester,
      List<GameCollection> entries, {
      List<PlatformGame>? platforms,
      Game? game,
    }) async {
      remote.onFetchGame = (_) async =>
          (game: game ?? catan, platformGames: platforms ?? [tabletop, steam]);
      await show(tester, collection: collectionOf(() => Stream.value(entries)));
    }

    Finder chip(String platformGameId) =>
        find.byKey(GameDetailScreen.platformKey(platformGameId));
    Finder checkOn(String platformGameId) => find.descendant(
      of: chip(platformGameId),
      matching: find.byIcon(Icons.check),
    );
    Finder actionChipOf(String platformGameId) => find.descendant(
      of: chip(platformGameId),
      matching: find.byType(ActionChip),
    );
    final addButton = find.byKey(GameDetailScreen.addKey);

    Future<void> tapChip(WidgetTester tester, String platformGameId) async {
      await tester.ensureVisible(chip(platformGameId));
      await tester.pumpAndSettle();
      await tester.tap(chip(platformGameId));
      await tester.pump();
    }

    /// Expects the chips plain, as labels: no action, no check, and nothing
    /// said of ownership.
    void expectPlain(WidgetTester tester) {
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byType(Chip), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsNothing);
      expect(addButton, findsNothing);
      expect(find.bySemanticsLabel(RegExp('collection')), findsNothing);
      expect(find.bySemanticsLabel('Tabletop'), findsOneWidget);
    }

    testWidgets('owned chips carry the check and say so; unowned ones say '
        'add', (tester) async {
      await showOwning(tester, [entry('pg_1', GameMedium.physical)]);

      expect(checkOn('pg_1'), findsOneWidget);
      expect(checkOn('pg_2'), findsNothing);

      // One node each, a button that a reader can press, named in full: the
      // shown platform name is not read again on its own.
      for (final spoken in [ownedSpoken, notOwnedSpoken]) {
        expect(
          tester.getSemantics(find.bySemanticsLabel(spoken)),
          isSemantics(
            label: spoken,
            isButton: true,
            hasTapAction: true,
            isFocusable: true,
          ),
        );
      }
      expect(find.bySemanticsLabel('Tabletop'), findsNothing);
      expect(find.bySemanticsLabel('Steam'), findsNothing);

      // Filled against outlined, from the roles the contrast test checks.
      final scheme = Theme.of(tester.element(chip('pg_1'))).colorScheme;
      final owned = tester.widget<ActionChip>(actionChipOf('pg_1'));
      expect(owned.backgroundColor, scheme.primary);
      expect(owned.side, BorderSide.none);
      expect(owned.labelStyle?.color, scheme.onPrimary);
      expect(tester.widget<Icon>(checkOn('pg_1')).color, scheme.onPrimary);
      final notOwned = tester.widget<ActionChip>(actionChipOf('pg_2'));
      expect(notOwned.backgroundColor?.a ?? 0, 0);
      expect(notOwned.side?.color, scheme.primary);
      expect(notOwned.labelStyle?.color, scheme.primary);
    });

    testWidgets('tapping an owned chip opens its entries', (tester) async {
      // Tabletop has no picture of its own, so its copies show the game's;
      // Steam's show Steam's.
      await showOwning(tester, [
        entry('pg_1', GameMedium.physical),
        entry('pg_1', GameMedium.digital),
        entry('pg_2', GameMedium.digital),
      ], game: catan.copyWith(thumbnail: 'https://example.com/catan.png'));

      await tapChip(tester, 'pg_1');
      await tapChip(tester, 'pg_2');

      expect(openedOwned, [
        [
          for (final medium in [GameMedium.physical, GameMedium.digital])
            GameCollectionListItem(
              entry: entry('pg_1', medium),
              gameId: 'g_catan',
              title: 'Catan',
              subtitle: 'Trade, build, settle',
              platformName: 'Tabletop',
              thumbnail: 'https://example.com/catan.png',
            ),
        ],
        [
          GameCollectionListItem(
            entry: entry('pg_2', GameMedium.digital),
            gameId: 'g_catan',
            title: 'Catan',
            subtitle: 'Trade, build, settle',
            platformName: 'Steam',
            thumbnail: 'https://example.com/steam.png',
          ),
        ],
      ]);
      expect(adds, isEmpty);
    });

    testWidgets("an owned copy's picture falls back through each one's full "
        'image (#709)', (tester) async {
      // Steam has only a full image of its own, which beats the game's
      // thumbnail; Tabletop has none, and the game has only a full image.
      await showOwning(
        tester,
        [entry('pg_1', GameMedium.physical), entry('pg_2', GameMedium.digital)],
        platforms: [
          tabletop,
          steam.copyWith(thumbnail: null, image: 'https://example.com/s.png'),
        ],
        game: catan.copyWith(image: 'https://example.com/catan_full.png'),
      );

      await tapChip(tester, 'pg_1');
      await tapChip(tester, 'pg_2');

      expect(openedOwned.map((items) => items.single.thumbnail), [
        'https://example.com/catan_full.png',
        'https://example.com/s.png',
      ]);
    });

    testWidgets('tapping an unowned chip opens the add with that platform '
        'chosen', (tester) async {
      await showOwning(tester, [entry('pg_1', GameMedium.physical)]);

      await tapChip(tester, 'pg_2');

      expect(adds, hasLength(1));
      expect(adds.single.platformGameId, 'pg_2');
      expect(adds.single.options, [
        CollectionAddOption(
          platformGame: tabletop,
          freeMediums: {GameMedium.digital},
        ),
        CollectionAddOption(
          platformGame: steam,
          freeMediums: {GameMedium.physical, GameMedium.digital},
        ),
      ]);
      expect(openedOwned, isEmpty);
    });

    testWidgets('the Add button offers only platforms with a free medium', (
      tester,
    ) async {
      await showOwning(tester, [
        entry('pg_1', GameMedium.physical),
        entry('pg_1', GameMedium.digital),
        entry('pg_2', GameMedium.digital),
      ]);

      expect(
        find.descendant(
          of: addButton,
          matching: find.text('Add to collection'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      await tester.tap(addButton);
      await tester.pump();

      expect(adds, hasLength(1));
      expect(adds.single.platformGameId, isNull);
      expect(adds.single.options, [
        CollectionAddOption(
          platformGame: steam,
          freeMediums: {GameMedium.physical},
        ),
      ]);
    });

    testWidgets('the Add button is absent when everything is owned in both '
        'mediums', (tester) async {
      await showOwning(tester, [
        for (final id in ['pg_1', 'pg_2'])
          for (final medium in GameMedium.values) entry(id, medium),
      ]);

      expect(checkOn('pg_1'), findsOneWidget);
      expect(checkOn('pg_2'), findsOneWidget);
      expect(addButton, findsNothing);
    });

    testWidgets('only an owned platform draws a check, and says so', (
      tester,
    ) async {
      final owned = StreamController<List<GameCollection>>();
      addTearDown(owned.close);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
      await show(tester, collection: collectionOf(() => owned.stream));

      owned.add(const []);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsNothing);
      expect(addButton, findsOneWidget);

      owned.add([entry('pg_2', GameMedium.digital)]);
      await tester.pumpAndSettle();
      expect(checkOn('pg_2'), findsOneWidget);
      expect(checkOn('pg_1'), findsNothing);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(
        find.bySemanticsLabel('Steam, in your collection, opens it there'),
        findsOneWidget,
      );
    });

    testWidgets('no ownership legend under the chips', (tester) async {
      await showOwning(tester, [entry('pg_1', GameMedium.physical)]);

      expect(checkOn('pg_1'), findsOneWidget);
      expect(find.text('In your collection'), findsNothing);
      expect(find.bySemanticsLabel('In your collection'), findsNothing);
    });

    testWidgets('a chip focused from the keyboard is ringed, owned or not', (
      tester,
    ) async {
      await showOwning(tester, [entry('pg_1', GameMedium.physical)]);

      /// The ring [BgeFocusRing] draws around [platformGameId]'s chip, or
      /// null while it draws none.
      Border? ringOn(String platformGameId) {
        final ring = find.descendant(
          of: find.descendant(
            of: chip(platformGameId),
            matching: find.byType(BgeFocusRing),
          ),
          matching: find.byType(DecoratedBox),
        );
        return (tester.widget<DecoratedBox>(ring.first).decoration
                    as BoxDecoration)
                .border
            as Border?;
      }

      /// Tabs until [platformGameId]'s chip has the focus.
      Future<void> tabTo(String platformGameId) async {
        for (var i = 0; i < 10; i++) {
          final focused = FocusManager.instance.primaryFocus?.context;
          if (focused != null &&
              find
                  .descendant(
                    of: chip(platformGameId),
                    matching: find.byWidget(focused.widget),
                  )
                  .evaluate()
                  .isNotEmpty) {
            return;
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        fail('Tab never reached $platformGameId');
      }

      expect(ringOn('pg_1'), isNull);
      expect(ringOn('pg_2'), isNull);

      await tabTo('pg_1');
      final scheme = Theme.of(tester.element(chip('pg_1'))).colorScheme;
      expect(ringOn('pg_1')?.top.color, scheme.primary);
      expect(ringOn('pg_2'), isNull);
      // Drawn a margin out from the chip's own edge, where it stands on the
      // surface rather than on a filled chip's own colour.
      final margin = BgeTokens.of(tester.element(chip('pg_1'))).spaceXs;
      final ringRect = tester.getRect(
        find
            .descendant(
              of: find.descendant(
                of: chip('pg_1'),
                matching: find.byType(BgeFocusRing),
              ),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(ringRect, tester.getRect(actionChipOf('pg_1')).inflate(margin));
      // The margin moves no chip: the first lines up with the heading.
      expect(
        tester.getRect(actionChipOf('pg_1')).left,
        tester.getRect(find.text('Available on')).left,
      );

      await tabTo('pg_2');
      expect(ringOn('pg_1'), isNull);
      expect(ringOn('pg_2')?.top.color, scheme.primary);

      // A touch hides it, though the chip keeps the focus.
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      expect(ringOn('pg_2'), isNull);
    });

    testWidgets("the ring follows the chip's own corners, a margin out", (
      tester,
    ) async {
      await showOwning(tester, [entry('pg_1', GameMedium.physical)]);
      final margin = BgeTokens.of(tester.element(chip('pg_1'))).spaceXs;

      // The corners the chip is drawn with, whatever the theme or Material
      // makes them, owned and not.
      for (final id in ['pg_1', 'pg_2']) {
        final shape = tester
            .widget<Material>(
              find
                  .descendant(
                    of: actionChipOf(id),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .shape;
        expect(shape, isA<RoundedRectangleBorder>(), reason: id);
        final corner = (shape! as RoundedRectangleBorder).borderRadius
            .resolve(TextDirection.ltr)
            .topLeft;
        final ring = tester
            .widget<BgeFocusRing>(
              find.descendant(
                of: chip(id),
                matching: find.byType(BgeFocusRing),
              ),
            )
            .borderRadius
            .topLeft;
        expect(ring.x, corner.x + margin, reason: id);
        expect(ring.y, corner.y + margin, reason: id);
      }
    });

    testWidgets('a one-letter platform keeps a 48 dp square tap target', (
      tester,
    ) async {
      final letter = PlatformGame(
        id: 'pg_4',
        gameId: 'g_catan',
        platformId: 'plat_i',
        platformName: 'I',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      // The test font draws every letter an em wide, so it takes small text
      // to make a one-letter chip narrower than the target, as an "I" is in
      // a real face at the normal size.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(0.25)),
          child: catalogApp(
            Scaffold(
              body: GameDetailPlatforms(
                game: catan,
                // Second in its row, clear of the row's start, where the
                // slot's margin is drawn into the page's padding.
                platformGames: [tabletop, letter],
                collection: collectionOf(() => Stream.value(const [])),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final target = tester.getRect(chip('pg_4'));
      final drawn = tester.getRect(actionChipOf('pg_4'));
      expect(target.width, greaterThanOrEqualTo(48));
      expect(target.height, greaterThanOrEqualTo(48));
      expect(drawn.width, lessThan(target.width - 2 * 4));

      // Beside the chip, inside its target.
      await tester.tapAt(Offset(target.left + 1, target.center.dy));
      await tester.pump();

      expect(adds.single.platformGameId, 'pg_4');
    });

    testWidgets('a one-letter platform starting its row keeps 48 dp of its '
        'tap target where a press reaches it', (tester) async {
      final letter = PlatformGame(
        id: 'pg_4',
        gameId: 'g_catan',
        platformId: 'plat_i',
        platformName: 'I',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(0.25)),
          child: catalogApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GameDetailPlatforms(
                  game: catan,
                  platformGames: [letter, tabletop],
                  collection: collectionOf(() => Stream.value(const [])),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The slot's start margin lies in the padding, outside the section,
      // where no press reaches it.
      final section = tester.getRect(find.byType(GameDetailPlatforms));
      final target = tester.getRect(chip('pg_4'));
      expect(target.left, lessThan(section.left));
      expect(target.right - section.left, greaterThanOrEqualTo(48));

      await tester.tapAt(Offset(target.left + 1, target.center.dy));
      await tester.pump();
      expect(adds, isEmpty);

      await tester.tapAt(Offset(section.left + 1, target.center.dy));
      await tester.pump();
      expect(adds.single.platformGameId, 'pg_4');
    });

    testWidgets('a press beside a chip, inside its tap target, presses it', (
      tester,
    ) async {
      await showOwning(tester, [entry('pg_1', GameMedium.physical)]);
      await tester.ensureVisible(chip('pg_2'));
      await tester.pumpAndSettle();

      final drawn = tester.getRect(actionChipOf('pg_2'));
      final target = tester.getRect(chip('pg_2'));
      expect(target.height, greaterThanOrEqualTo(48));
      expect(target.top, lessThan(drawn.top));
      await tester.tapAt(Offset(drawn.center.dx, target.top + 1));
      await tester.pump();

      expect(adds.single.platformGameId, 'pg_2');
    });

    testWidgets('chips follow the ownership stream', (tester) async {
      final owned = StreamController<List<GameCollection>>();
      addTearDown(owned.close);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
      await show(tester, collection: collectionOf(() => owned.stream));

      owned.add(const []);
      await tester.pumpAndSettle();
      expect(checkOn('pg_1'), findsNothing);
      expect(addButton, findsOneWidget);
      expect(find.bySemanticsLabel(notOwnedSpoken), findsOneWidget);

      owned.add([entry('pg_1', GameMedium.physical)]);
      await tester.pumpAndSettle();
      expect(checkOn('pg_1'), findsOneWidget);
      expect(find.bySemanticsLabel(ownedSpoken), findsOneWidget);
      expect(addButton, findsOneWidget);

      owned.add([
        for (final id in ['pg_1', 'pg_2'])
          for (final medium in GameMedium.values) entry(id, medium),
      ]);
      await tester.pumpAndSettle();
      expect(checkOn('pg_2'), findsOneWidget);
      expect(addButton, findsNothing);

      // The entry page removes the copies: the chips say add again, the checks
      // go and the button comes back.
      owned.add(const []);
      await tester.pumpAndSettle();
      expect(checkOn('pg_1'), findsNothing);
      expect(checkOn('pg_2'), findsNothing);
      expect(
        find.bySemanticsLabel('Tabletop, not in your collection, add'),
        findsOneWidget,
      );
      expect(addButton, findsOneWidget);

      // One watch over the page's platforms, whatever it answers.
      expect(watched, [
        {'pg_1', 'pg_2'},
      ]);
    });

    // A Tabletop platform offers Physical only (#797), so the page needs the
    // type the server sends; the shared fixture has none.
    final boardOnly = PlatformGame(
      id: 'pg_1',
      gameId: 'g_catan',
      platformId: 'plat_tabletop',
      platformName: 'Tabletop',
      platformType: PlatformType.tabletop,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

    testWidgets('Tabletop owned as Physical is owned with nothing left to '
        'add', (tester) async {
      await showOwning(
        tester,
        [entry('pg_1', GameMedium.physical)],
        platforms: [boardOnly],
      );

      expect(checkOn('pg_1'), findsOneWidget);
      expect(addButton, findsNothing);
    });

    testWidgets('Tabletop owned only as Digital still shows owned, opens the '
        'copy, and the Add button offers Physical', (tester) async {
      await showOwning(
        tester,
        [entry('pg_1', GameMedium.digital)],
        platforms: [boardOnly],
      );

      expect(checkOn('pg_1'), findsOneWidget);
      expect(find.bySemanticsLabel(ownedSpoken), findsOneWidget);
      await tapChip(tester, 'pg_1');
      expect(
        openedOwned.single.single.entry,
        entry('pg_1', GameMedium.digital),
      );
      expect(adds, isEmpty);

      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      await tester.tap(addButton);
      await tester.pump();
      expect(adds.single.options, [
        CollectionAddOption(
          platformGame: boardOnly,
          freeMediums: {GameMedium.physical},
        ),
      ]);
    });

    testWidgets('the watch follows the platforms, not each rebuild', (
      tester,
    ) async {
      final streams = <StreamController<List<GameCollection>>>[];
      Stream<List<GameCollection>> next() {
        final owned = StreamController<List<GameCollection>>();
        addTearDown(owned.close);
        streams.add(owned);
        return owned.stream;
      }

      Future<void> platforms(
        List<PlatformGame> platformGames, {
        bool collection = true,
      }) async {
        await tester.pumpWidget(
          catalogApp(
            Scaffold(
              body: GameDetailPlatforms(
                game: catan,
                platformGames: platformGames,
                collection: collection ? collectionOf(next) : null,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await platforms([tabletop, steam]);
      streams.single.add([entry('pg_1', GameMedium.physical)]);
      await tester.pumpAndSettle();

      // A new list of the same platforms and a new collection, as a rebuild
      // from above hands over: the watch and its answer stay.
      await platforms([steam, tabletop]);
      expect(watched, [
        {'pg_1', 'pg_2'},
      ]);
      expect(checkOn('pg_1'), findsOneWidget);

      // A platform more, which the last answer says nothing of.
      await platforms([tabletop, steam, nintendoSwitch]);
      expect(watched.last, {'pg_1', 'pg_2', 'pg_3'});
      expect(streams.first.hasListener, isFalse);
      expect(find.byType(ActionChip), findsNothing);
      streams.last.add([entry('pg_3', GameMedium.digital)]);
      await tester.pumpAndSettle();
      expect(checkOn('pg_3'), findsOneWidget);

      // No collection, no watch.
      await platforms([tabletop, steam, nintendoSwitch], collection: false);
      expect(streams[1].hasListener, isFalse);
      expect(find.byType(ActionChip), findsNothing);

      // And none once the page goes.
      await platforms([tabletop, steam, nintendoSwitch]);
      expect(watched, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(streams.last.hasListener, isFalse);
    });

    testWidgets('before ownership answers, chips are plain and nothing is '
        'offered', (tester) async {
      final owned = StreamController<List<GameCollection>>();
      addTearDown(owned.close);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
      await show(tester, collection: collectionOf(() => owned.stream));

      expectPlain(tester);
      await tester.tap(chip('pg_2'));
      await tester.pump();
      expect(adds, isEmpty);
      expect(openedOwned, isEmpty);
    });

    testWidgets('after the ownership watch fails, chips are plain again and '
        'the add offers every platform in either medium', (tester) async {
      final owned = StreamController<List<GameCollection>>();
      addTearDown(owned.close);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
      await show(tester, collection: collectionOf(() => owned.stream));
      owned.add([
        for (final id in ['pg_1', 'pg_2'])
          for (final medium in GameMedium.values) entry(id, medium),
      ]);
      await tester.pumpAndSettle();
      expect(checkOn('pg_1'), findsOneWidget);
      expect(addButton, findsNothing);

      owned.addError(StateError('the cache is gone'));
      await tester.pumpAndSettle();

      // Ownership is unknown, so nothing is said of it.
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byType(Chip), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.bySemanticsLabel(RegExp('in your collection')), findsNothing);
      expect(find.bySemanticsLabel('Tabletop'), findsOneWidget);

      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      await tester.tap(addButton);
      await tester.pump();
      expect(adds.single.platformGameId, isNull);
      expect(adds.single.options, [
        for (final platformGame in [tabletop, steam])
          CollectionAddOption(
            platformGame: platformGame,
            freeMediums: GameMedium.values.toSet(),
          ),
      ]);
    });

    /// Whether the primary focus is on a node built inside [finder].
    bool focusIn(Finder finder) {
      final focused = FocusManager.instance.primaryFocus?.context;
      return focused != null &&
          find
              .descendant(
                of: finder,
                matching: find.byElementPredicate((e) => identical(e, focused)),
              )
              .evaluate()
              .isNotEmpty;
    }

    /// Everything on Tabletop, and Steam's physical copy: the Add button
    /// offers Steam's digital copy alone.
    final allButSteamDigital = [
      entry('pg_1', GameMedium.physical),
      entry('pg_1', GameMedium.digital),
      entry('pg_2', GameMedium.physical),
    ];
    final everything = [
      ...allButSteamDigital,
      entry('pg_2', GameMedium.digital),
    ];

    testWidgets('focus on the Add button as it goes moves to the chip of the '
        'platform just filled', (tester) async {
      final owned = StreamController<List<GameCollection>>();
      addTearDown(owned.close);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
      await show(tester, collection: collectionOf(() => owned.stream));
      owned.add(allButSteamDigital);
      await tester.pumpAndSettle();
      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(
          find.descendant(
            of: addButton,
            matching: find.text('Add to collection'),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      expect(focusIn(addButton), isTrue);

      owned.add(everything);
      await tester.pumpAndSettle();

      expect(addButton, findsNothing);
      expect(focusIn(chip('pg_2')), isTrue);
    });

    testWidgets('the Add button going under the open add leaves focus to come '
        'back to the chip before it', (tester) async {
      final owned = StreamController<List<GameCollection>>();
      addTearDown(owned.close);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
      late BuildContext addContext;
      await show(
        tester,
        collection: GameDetailCollection(
          watchOwned: (_) => owned.stream,
          onAdd: (context, game, options, {platformGameId}) => unawaited(
            showDialog<void>(
              context: context,
              builder: (context) {
                addContext = context;
                return const AlertDialog(content: Text('The add'));
              },
            ),
          ),
          onOpenOwned: (context, items) {},
        ),
      );
      owned.add(allButSteamDigital);
      await tester.pumpAndSettle();
      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();

      // From the keyboard: Steam's chip, Tab to the button, Enter.
      Focus.of(
        tester.element(
          find.descendant(of: chip('pg_2'), matching: find.text('Steam')),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusIn(addButton), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('The add'), findsOneWidget);

      owned.add(everything);
      await tester.pumpAndSettle();
      expect(addButton, findsNothing);
      Navigator.of(addContext).pop();
      await tester.pumpAndSettle();

      expect(focusIn(chip('pg_2')), isTrue);
    });

    testWidgets('without a collection, chips are plain and there is no '
        'button', (tester) async {
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);

      await show(tester);

      expectPlain(tester);
      expect(watched, isEmpty);
    });

    testWidgets('at 320 dp and 2.0 text the chips, key and button fit', (
      tester,
    ) async {
      const view = Size(320, 640);
      useViewSize(tester, view);
      final longest = PlatformGame(
        id: 'pg_4',
        gameId: 'g_catan',
        platformId: 'plat_nes',
        platformName: 'Nintendo Entertainment System Classic Edition',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      remote.onFetchGame = (_) async => (
        game: catan,
        platformGames: [tabletop, steam, nintendoSwitch, longest],
      );
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: view,
            textScaler: TextScaler.linear(2),
          ),
          child: catalogApp(
            GameDetailScreen(
              gameId: 'g_catan',
              remote: remote,
              collection: collectionOf(
                () => Stream.value([
                  entry('pg_1', GameMedium.physical),
                  entry('pg_3', GameMedium.physical),
                  entry('pg_3', GameMedium.digital),
                ]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(checkOn('pg_3'), findsOneWidget);
      for (final target in [
        chip('pg_1'),
        chip('pg_2'),
        chip('pg_3'),
        chip('pg_4'),
        addButton,
      ]) {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        final rect = tester.getRect(target);
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$target');
        expect(rect.right, lessThanOrEqualTo(view.width), reason: '$target');
      }
      // A name too long for any chip at this size is scaled down to fit:
      // laid out at full width, and drawn inside its chip.
      final fitted = find.descendant(
        of: chip('pg_4'),
        matching: find.byType(FittedBox),
      );
      final fullWidth = tester
          .renderObject<RenderBox>(
            find.descendant(of: fitted, matching: find.byType(RichText)),
          )
          .size
          .width;
      expect(fullWidth, greaterThan(tester.getSize(fitted).width));
      expect(
        tester.getRect(fitted).right,
        lessThanOrEqualTo(tester.getRect(actionChipOf('pg_4')).right),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('the header (#735)', () {
    Future<void> showAt(
      WidgetTester tester, {
      required double scale,
      double width = 320,
      String title = 'Wingspan',
    }) async {
      final view = Size(width, 640);
      useViewSize(tester, view);
      remote.onFetchGame = (_) async => (
        game: catan.copyWith(title: title),
        platformGames: const <PlatformGame>[],
      );
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: view,
            textScaler: TextScaler.linear(scale),
          ),
          child: catalogApp(
            GameDetailScreen(gameId: 'g_catan', remote: remote),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder cover() => find.byType(BgeThumbnail);

    /// Expects the page's title under the cover, on one line at [scale].
    void expectUnderCoverOnOneLine(WidgetTester tester, double scale) {
      // The app bar repeats the title, after the page's own in the tree.
      final title = find.text('Wingspan').first;
      expect(
        tester.getTopLeft(title).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(cover()).dy),
      );
      final paragraph = tester.renderObject<RenderParagraph>(title);
      final style = tester.widget<Text>(title).style!;
      final oneLine = TextPainter(
        text: TextSpan(text: 'Wingspan', style: style),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.linear(scale),
      )..layout();
      addTearDown(oneLine.dispose);
      expect(paragraph.size.height, moreOrLessEquals(oneLine.height));
      expect(tester.takeException(), isNull);
    }

    testWidgets('at 320 dp and 2.0 text the title sits under the cover and no '
        'word breaks', (tester) async {
      await showAt(tester, scale: 2);

      expectUnderCoverOnOneLine(tester, 2);
    });

    testWidgets('at 320 dp and 1.0 text the title goes under the cover and no '
        'word breaks', (tester) async {
      await showAt(tester, scale: 1);

      expectUnderCoverOnOneLine(tester, 1);
    });

    testWidgets('at 1.0 text the title stays beside the cover where it has 8 '
        'ems', (tester) async {
      await showAt(tester, scale: 1, width: 430);

      expect(
        tester.getTopLeft(find.text('Wingspan').first).dx,
        greaterThanOrEqualTo(tester.getTopRight(cover()).dx),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets("the cover draws the game's whole image, not a crop", (
      tester,
    ) async {
      await showAt(tester, scale: 1, width: 430);

      expect(tester.widget<BgeThumbnail>(cover()).whole, isTrue);
    });

    testWidgets('the cover falls back to the thumbnail', (tester) async {
      final png = (await tester.runAsync(() => solidPng(8, 8)))!;
      useViewSize(tester, const Size(430, 640));
      remote.onFetchGame = (_) async => (
        game: catan.copyWith(
          image: 'https://example.com/full.png',
          thumbnail: 'https://example.com/small.png',
        ),
        platformGames: const <PlatformGame>[],
      );
      await tester.pumpWidget(
        BgeImageSource(
          // The full image is not served, so it errors; the thumbnail is.
          resolve: (url) =>
              url == 'https://example.com/small.png' ? MemoryImage(png) : null,
          child: catalogApp(
            GameDetailScreen(gameId: 'g_catan', remote: remote),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await pumpUntilDecoded(tester, cover());
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: cover(), matching: find.byType(RawImage)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cover(),
          matching: find.byIcon(Icons.casino_outlined),
        ),
        findsNothing,
      );
    });

    testWidgets('reading order stays cover, title, subtitle, facts', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      // Disposed in the test body: flutter_test checks for live handles
      // before its tear-downs run.
      try {
        for (final scale in [1.0, 2.0]) {
          await showAt(tester, scale: scale);

          // The cover is drawn without semantics, so a reader passes it, and
          // what it hears is the title, then the subtitle, then the facts.
          final heard = <String>[];
          void walk(SemanticsNode node) {
            final label = node.getSemanticsData().label;
            if (label.isNotEmpty) heard.add(label);
            node.visitChildren((child) {
              walk(child);
              return true;
            });
          }

          var root = tester.getSemantics(find.text('Wingspan').first);
          while (root.parent != null) {
            root = root.parent!;
          }
          walk(root);
          // The app bar repeats the title elsewhere in the tree, so the
          // header's own is the one right before the subtitle.
          expect(
            heard.where((l) => l == 'Wingspan'),
            hasLength(2),
            reason: '$heard at $scale',
          );
          final subtitle = heard.indexOf('Trade, build, settle');
          expect(subtitle, greaterThan(0), reason: '$heard at $scale');
          expect(heard[subtitle - 1], 'Wingspan', reason: '$heard at $scale');
          expect(
            heard[subtitle + 1],
            startsWith('Type, Base game'),
            reason: '$heard at $scale',
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      } finally {
        handle.dispose();
      }
    });
  });

  group('Edit (#1290)', () {
    final mine = catan.copyWith(createdById: 'u_me');
    final theirs = catan.copyWith(createdById: 'u_other');

    Finder edit() => find.byKey(GameDetailScreen.editKey);

    /// Whether keyboard focus is on the app bar's Back button.
    bool backFocused() {
      final focused = FocusManager.instance.primaryFocus?.context;
      return focused != null &&
          focused.mounted &&
          focused.findAncestorWidgetOfExactType<BackButton>() != null;
    }

    /// Shows [shown] from the server, with Edit wired to [onEdit], or to
    /// one that closes at once, and the page hearing [edited].
    Future<void> showWith(
      WidgetTester tester, {
      Game? shown,
      CallerAccessRepository? access,
      String? userId = 'u_me',
      String? Function()? readUserId,
      Future<void> Function(String gameId)? onEdit,
      Stream<String>? edited,
      FakeGamesCache? cache,
    }) async {
      final game = shown ?? catan;
      remote.onFetchGame ??= (_) async =>
          (game: game, platformGames: const <PlatformGame>[]);
      await show(
        tester,
        access: access,
        userId: userId,
        readUserId: readUserId,
        cache: cache,
        onEdit: onEdit ?? (_) async {},
        edited: edited,
      );
    }

    testWidgets('Edit shows for all-extent access', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await showWith(
          tester,
          shown: theirs,
          access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        );

        expect(edit(), findsOneWidget);
        expect(find.byTooltip('Edit game'), findsOneWidget);
        // Named once, by its label: the tooltip is kept out of semantics.
        expect(find.bySemanticsLabel('Edit game'), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });

    testWidgets("Edit shows for some-extent on own game, hidden on another's", (
      tester,
    ) async {
      final access = FakeCallerAccessRepository(_mayUpdate(AccessExtent.some));

      await showWith(tester, shown: mine, access: access);
      expect(edit(), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      remote.onFetchGame = null;
      await showWith(tester, shown: theirs, access: access);
      expect(edit(), findsNothing);
    });

    testWidgets('Edit hidden when access unknown or null', (tester) async {
      await showWith(tester, access: FakeCallerAccessRepository());
      expect(edit(), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await showWith(tester);
      expect(edit(), findsNothing);
    });

    testWidgets('Edit hidden without a way to open the edit', (tester) async {
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: const <PlatformGame>[]);
      await show(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        userId: 'u_me',
      );

      expect(edit(), findsNothing);
    });

    testWidgets('Edit hidden on a from-cache page', (tester) async {
      remote.onFetchGame = (_) async => throw unreachable();

      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        cache: FakeGamesCache([catan]),
      );

      expect(find.byKey(GameDetailScreen.fromCacheBannerKey), findsOneWidget);
      expect(edit(), findsNothing);
    });

    testWidgets('Edit appears when access changes to allow', (tester) async {
      final access = FakeCallerAccessRepository();
      await showWith(tester, access: access);
      expect(edit(), findsNothing);

      access.current = _mayUpdate(AccessExtent.all);
      await tester.pumpAndSettle();
      expect(edit(), findsOneWidget);

      access.current = _mayUpdate(AccessExtent.none);
      await tester.pumpAndSettle();
      expect(edit(), findsNothing);
    });

    testWidgets('follows a new access handed to it', (tester) async {
      await showWith(tester, access: FakeCallerAccessRepository());
      expect(edit(), findsNothing);

      final next = FakeCallerAccessRepository();
      await showWith(tester, access: next);
      next.current = _mayUpdate(AccessExtent.all);
      await tester.pumpAndSettle();

      expect(edit(), findsOneWidget);
    });

    testWidgets("the game's id told as edited re-reads it, and another "
        "game's id doesn't", (tester) async {
      final edited = StreamController<String>.broadcast();
      addTearDown(edited.close);
      var reads = 0;
      remote.onFetchGame = (_) async => (
        game: ++reads == 1 ? catan : catan.copyWith(title: 'Catan: Revised'),
        platformGames: const <PlatformGame>[],
      );
      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        edited: edited.stream,
      );
      expect(reads, 1);

      edited.add('g_other');
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.text('Catan: Revised'), findsNothing);

      edited.add('g_catan');
      await tester.pumpAndSettle();

      expect(reads, 2);
      expect(find.text('Catan: Revised'), findsWidgets);
      // No loading state between: the page stays, with Edit in its place.
      expect(find.byKey(GameDetailScreen.loadingKey), findsNothing);
      expect(edit(), findsOneWidget);
    });

    testWidgets('hears a new stream of edits handed to it, and not the old', (
      tester,
    ) async {
      final first = StreamController<String>.broadcast();
      final second = StreamController<String>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      await showWith(tester, edited: first.stream);
      await showWith(tester, edited: second.stream);
      expect(remote.calls, ['fetchGame(g_catan)']);
      expect(first.hasListener, isFalse);

      second.add('g_catan');
      await tester.pumpAndSettle();

      expect(remote.calls, ['fetchGame(g_catan)', 'fetchGame(g_catan)']);
    });

    testWidgets("a rebuild with the same controller's stream keeps its one "
        'subscription', (tester) async {
      var listens = 0;
      final edited = StreamController<String>.broadcast(
        onListen: () => listens++,
      );
      addTearDown(edited.close);
      // Each `stream` is a new wrapper of the one controller.
      await showWith(tester, edited: edited.stream);
      await showWith(tester, edited: edited.stream);

      expect(listens, 1);
      edited.add('g_catan');
      await tester.pumpAndSettle();
      expect(remote.calls, ['fetchGame(g_catan)', 'fetchGame(g_catan)']);
    });

    testWidgets('an edit page taken away without a pop lets Edit open again', (
      tester,
    ) async {
      final opened = <Route<void>>[];
      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        // As go_router's push on the web: its future completes only on a
        // pop, and the browser's Back takes the page without one.
        onEdit: (_) {
          final route = MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('editing')),
          );
          opened.add(route);
          tester.state<NavigatorState>(find.byType(Navigator)).push(route);
          return Completer<void>().future;
        },
      );

      await tester.tap(edit());
      await tester.pumpAndSettle();
      expect(find.text('editing'), findsOneWidget);

      tester
          .state<NavigatorState>(find.byType(Navigator))
          .removeRoute(opened.single);
      await tester.pumpAndSettle();
      expect(find.text('editing'), findsNothing);

      await tester.tap(edit());
      await tester.pumpAndSettle();
      expect(opened, hasLength(2));
      expect(find.text('editing'), findsOneWidget);
    });

    testWidgets('closing the edit page reads nothing again', (tester) async {
      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
      );

      await tester.tap(edit());
      await tester.pumpAndSettle();

      expect(remote.calls, ['fetchGame(g_catan)']);
    });

    testWidgets('a user named only after the page was built counts for a '
        'game they created', (tester) async {
      String? user;
      final access = FakeCallerAccessRepository();
      await showWith(
        tester,
        shown: mine,
        access: access,
        readUserId: () => user,
      );
      expect(edit(), findsNothing);

      user = 'u_me';
      access.current = _mayUpdate(AccessExtent.some);
      await tester.pumpAndSettle();

      expect(edit(), findsOneWidget);
    });

    testWidgets('a second press while the edit is open opens nothing more', (
      tester,
    ) async {
      final edited = <String>[];
      final closed = Completer<void>();
      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        onEdit: (id) {
          edited.add(id);
          return closed.future;
        },
      );

      await tester.tap(edit());
      await tester.tap(edit());
      await tester.pump();
      expect(edited, ['g_catan']);

      closed.complete();
      await tester.pumpAndSettle();
      await tester.tap(edit());
      await tester.pump();
      expect(edited, ['g_catan', 'g_catan']);
    });

    testWidgets('an edit page that throws reads nothing and lets Edit open '
        'again', (tester) async {
      var calls = 0;
      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        onEdit: (_) async {
          calls++;
          throw StateError('the push failed');
        },
      );

      await tester.tap(edit());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(remote.calls, ['fetchGame(g_catan)']);

      await tester.tap(edit());
      await tester.pumpAndSettle();
      expect(calls, 2);
    });

    testWidgets('while the edit page is open, Edit keeps its name and says it '
        'is not available', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final closed = Completer<void>();
        await showWith(
          tester,
          access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
          onEdit: (_) => closed.future,
        );
        expect(
          tester.getSemantics(find.bySemanticsLabel('Edit game')),
          matchesSemantics(
            label: 'Edit game',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            isFocusable: true,
            hasFocusAction: true,
            hasTapAction: true,
          ),
        );

        await tester.tap(edit());
        await tester.pump();
        expect(
          tester.getSemantics(find.bySemanticsLabel('Edit game')),
          matchesSemantics(
            label: 'Edit game',
            isButton: true,
            hasEnabledState: true,
            isFocusable: true,
            hasFocusAction: true,
          ),
        );

        closed.complete();
        await tester.pumpAndSettle();
      } finally {
        handle.dispose();
      }
    });

    testWidgets('an edit told after the page has gone reads nothing, and '
        'the page stops hearing', (tester) async {
      final edited = StreamController<String>.broadcast();
      addTearDown(edited.close);
      final closed = Completer<void>();
      await showWith(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        onEdit: (_) => closed.future,
        edited: edited.stream,
      );
      await tester.tap(edit());
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      expect(edited.hasListener, isFalse);
      edited.add('g_catan');
      closed.complete();
      await tester.pumpAndSettle();

      expect(remote.calls, ['fetchGame(g_catan)']);
      expect(tester.takeException(), isNull);
    });

    /// Opens the detail over a page beneath it, as the list does, so it
    /// has a Back button.
    Future<void> push(
      WidgetTester tester, {
      CallerAccessRepository? access,
      Stream<String>? edited,
    }) async {
      await tester.pumpWidget(
        catalogApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => GameDetailScreen(
                    gameId: 'g_catan',
                    remote: remote,
                    access: access,
                    userId: () => 'u_me',
                    onEdit: (_) async {},
                    edited: edited,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      // The route's transition, timed: a held read's spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    /// Tabs until the keyboard is on Back.
    Future<void> tabToBack(WidgetTester tester) async {
      for (var i = 0; i < 10 && !backFocused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(backFocused(), isTrue);
    }

    for (final (name, access) in [
      (
        'with an access',
        () => FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
      ),
      ('without one', () => null),
    ]) {
      testWidgets('Back keeps keyboard focus as the game lands, $name', (
        tester,
      ) async {
        final read = Completer<GameWithPlatformGames>();
        remote.onFetchGame = (_) => read.future;
        await push(tester, access: access());
        expect(find.byKey(GameDetailScreen.loadingKey), findsOneWidget);
        await tabToBack(tester);

        read.complete((game: catan, platformGames: const <PlatformGame>[]));
        await tester.pumpAndSettle();

        expect(find.text('Trade, build, settle'), findsOneWidget);
        expect(backFocused(), isTrue);
      });
    }

    testWidgets('Back keeps keyboard focus as a refresh finds the game gone', (
      tester,
    ) async {
      final reread = Completer<GameWithPlatformGames>();
      var reads = 0;
      remote.onFetchGame = (_) async => ++reads == 1
          ? (game: catan, platformGames: const <PlatformGame>[])
          : reread.future;
      final edited = StreamController<String>.broadcast();
      addTearDown(edited.close);
      await push(
        tester,
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        edited: edited.stream,
      );
      edited.add('g_catan');
      await tester.pump();
      expect(reads, 2);
      await tabToBack(tester);

      reread.completeError(const GameNotFoundException('404'));
      await tester.pumpAndSettle();

      expect(find.byKey(GameDetailScreen.unavailableKey), findsOneWidget);
      expect(backFocused(), isTrue);
    });

    testWidgets('at 320 dp and 2.0 text, pushed, the title keeps its room '
        'beside Back and Edit', (tester) async {
      const view = Size(320, 640);
      useViewSize(tester, view);
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: const <PlatformGame>[]);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: view,
            textScaler: TextScaler.linear(2),
          ),
          child: catalogApp(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => GameDetailScreen(
                      gameId: 'g_catan',
                      remote: remote,
                      access: FakeCallerAccessRepository(
                        _mayUpdate(AccessExtent.all),
                      ),
                      onEdit: (_) async {},
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byType(BackButton), findsOneWidget);
      expect(edit(), findsOneWidget);
      expect(tester.getRect(edit()).right, lessThanOrEqualTo(view.width));
      // The app bar's title, in its own face, is drawn whole on one line.
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Catan'),
      );
      final paragraph = tester.renderObject<RenderParagraph>(title);
      expect(paragraph.didExceedMaxLines, isFalse);
      final whole = TextPainter(
        text: TextSpan(text: 'Catan', style: paragraph.text.style),
        textDirection: TextDirection.ltr,
        textScaler: paragraph.textScaler,
      )..layout();
      addTearDown(whole.dispose);
      expect(paragraph.size.width, greaterThanOrEqualTo(whole.width));
      expect(tester.takeException(), isNull);
    });
  });

  group('Share (#1577)', () {
    /// The ids Share was pressed for, and what each press was made on.
    late List<String> shared;
    late List<BuildContext> pressedOn;

    setUp(() {
      shared = [];
      pressedOn = [];
    });

    BgeShareLink link({bool opensSheet = true}) => BgeShareLink(
      opensSheet: opensSheet,
      share: (context, id) async {
        shared.add(id);
        pressedOn.add(context);
      },
    );

    final mine = catan.copyWith(createdById: 'u_me');
    final theirs = catan.copyWith(createdById: 'u_other');

    Finder menuButton() => find.byKey(GameDetailScreen.moreActionsKey);

    Finder shareItem() => find.byKey(GameDetailScreen.shareKey);

    Finder goOn() => find.byKey(GameDetailScreen.shareAnywayKey);

    Finder warning() => find.text('Not everyone can see this game');

    bool menuButtonFocused(WidgetTester tester) => Focus.of(
      tester.element(
        find.descendant(of: menuButton(), matching: find.byType(Icon)),
      ),
    ).hasPrimaryFocus;

    void serve(Game game) =>
        remote.onFetchGame = (_) async =>
            (game: game, platformGames: const <PlatformGame>[]);

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(menuButton());
      await tester.pumpAndSettle();
    }

    /// Opens the menu and presses its one item.
    Future<void> pressShare(WidgetTester tester) async {
      await openMenu(tester);
      await tester.tap(shareItem());
      await tester.pumpAndSettle();
    }

    testWidgets('a loaded game shows Edit and then More actions', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        serve(catan);
        await show(
          tester,
          access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
          onEdit: (_) async {},
          shareLink: link(),
        );

        expect(find.byTooltip('More actions'), findsOneWidget);
        expect(
          tester.getRect(find.byKey(GameDetailScreen.editKey)).right,
          lessThanOrEqualTo(tester.getRect(menuButton()).left),
        );
        expect(
          tester.getSemantics(menuButton()),
          // Named by its tooltip, as every icon button in an app bar is.
          isSemantics(
            tooltip: 'More actions',
            isButton: true,
            hasTapAction: true,
            hasExpandedState: true,
            isExpanded: false,
          ),
        );

        await openMenu(tester);

        expect(
          tester.widgetList<MenuItemButton>(find.byType(MenuItemButton)),
          hasLength(1),
        );
        expect(
          tester.getSemantics(menuButton()),
          isSemantics(hasExpandedState: true, isExpanded: true),
        );
        expect(
          tester.getSemantics(shareItem()),
          isSemantics(
            label: 'Share link',
            isEnabled: true,
            hasTapAction: true,
          ),
        );
      } finally {
        handle.dispose();
      }
    });

    testWidgets('someone who may not edit gets More actions alone', (
      tester,
    ) async {
      serve(catan);
      await show(tester, shareLink: link());

      expect(find.byKey(GameDetailScreen.editKey), findsNothing);
      expect(menuButton(), findsOneWidget);
    });

    testWidgets("a game from this device's copy shows More actions too", (
      tester,
    ) async {
      remote.onFetchGame = (_) async => throw unreachable();
      await show(
        tester,
        cache: FakeGamesCache([catan]),
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        onEdit: (_) async {},
        shareLink: link(),
      );

      expect(find.byKey(GameDetailScreen.fromCacheBannerKey), findsOneWidget);
      expect(find.byKey(GameDetailScreen.editKey), findsNothing);
      await pressShare(tester);

      expect(shared, ['g_catan']);
    });

    testWidgets('a page with no game on it shows no menu', (tester) async {
      final pending = Completer<GameWithPlatformGames>();
      addTearDown(
        () => pending.complete((
          game: catan,
          platformGames: const <PlatformGame>[],
        )),
      );
      remote.onFetchGame = (_) => pending.future;
      await show(tester, shareLink: link(), settle: false);
      await tester.pump();
      expect(find.byKey(GameDetailScreen.loadingKey), findsOneWidget);
      expect(menuButton(), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      remote.onFetchGame = (_) async => throw unreachable();
      await show(tester, cache: FakeGamesCache(), shareLink: link());
      expect(find.byKey(GameDetailScreen.errorKey), findsOneWidget);
      expect(menuButton(), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      remote.onFetchGame = (_) async =>
          throw const GameNotFoundException('404');
      await show(tester, shareLink: link());
      expect(find.byKey(GameDetailScreen.unavailableKey), findsOneWidget);
      expect(menuButton(), findsNothing);
    });

    testWidgets('without a link to share there is no menu', (tester) async {
      serve(catan);
      await show(tester);

      expect(menuButton(), findsNothing);
    });

    testWidgets('the item reads Copy link where the link is copied', (
      tester,
    ) async {
      serve(catan);
      await show(tester, shareLink: link(opensSheet: false));
      await openMenu(tester);

      expect(
        find.descendant(of: shareItem(), matching: find.text('Copy link')),
        findsOneWidget,
      );
      expect(find.text('Share link'), findsNothing);
    });

    testWidgets("a public game shares at once, on the menu's button", (
      tester,
    ) async {
      serve(mine);
      await show(tester, userId: 'u_me', shareLink: link());
      final button = tester.getRect(menuButton());

      await pressShare(tester);

      expect(warning(), findsNothing);
      expect(shared, ['g_catan']);
      // The button is still there for a share sheet to point at; the item
      // went as the menu closed.
      final pressed = pressedOn.single;
      expect(pressed.mounted, isTrue);
      final box = pressed.findRenderObject()! as RenderBox;
      expect(box.localToGlobal(Offset.zero) & box.size, button);
      expect(shareItem(), findsNothing);
    });

    for (final reach in [
      Reach.private,
      Reach.friends,
      Reach.friendsOfFriends,
      Reach.extendedNetwork,
      Reach.unknown,
    ]) {
      testWidgets('a game the user created asks first when its reach is '
          '${reach.name}', (tester) async {
        serve(mine.copyWith(reach: reach));
        await show(tester, userId: 'u_me', shareLink: link());

        await pressShare(tester);

        expect(shared, isEmpty);
        expect(warning(), findsOneWidget);
        expect(
          find.text("People who can't see it can't open the link."),
          findsOneWidget,
        );
        expect(
          [
            for (final action in tester.widgetList<TextButton>(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(TextButton),
              ),
            ))
              (action.child! as Text).data,
          ],
          ['Cancel', 'Share link'],
        );

        await tester.tap(goOn());
        await tester.pumpAndSettle();

        expect(warning(), findsNothing);
        expect(shared, ['g_catan']);
        expect(pressedOn.single.mounted, isTrue);
      });
    }

    testWidgets("the warning's action reads Copy link where the link is "
        'copied', (tester) async {
      serve(mine.copyWith(reach: Reach.private));
      await show(tester, userId: 'u_me', shareLink: link(opensSheet: false));

      await pressShare(tester);

      expect(
        find.descendant(of: goOn(), matching: find.text('Copy link')),
        findsOneWidget,
      );
    });

    testWidgets('Cancel shares nothing, and focus returns to the menu '
        'button', (tester) async {
      serve(mine.copyWith(reach: Reach.private));
      await show(tester, userId: 'u_me', shareLink: link());
      await pressShare(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(warning(), findsNothing);
      expect(shared, isEmpty);
      expect(menuButtonFocused(tester), isTrue);
    });

    testWidgets('Escape shares nothing, and focus returns to the menu '
        'button', (tester) async {
      serve(mine.copyWith(reach: Reach.private));
      await show(tester, userId: 'u_me', shareLink: link());
      await pressShare(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(warning(), findsNothing);
      expect(shared, isEmpty);
      expect(menuButtonFocused(tester), isTrue);
    });

    testWidgets('a game someone else created shares at once, whatever its '
        'reach', (tester) async {
      serve(theirs.copyWith(reach: Reach.private));
      await show(tester, userId: 'u_me', shareLink: link());

      await pressShare(tester);

      expect(warning(), findsNothing);
      expect(shared, ['g_catan']);
    });

    testWidgets('a game nobody is named as creating shares at once', (
      tester,
    ) async {
      serve(catan.copyWith(reach: Reach.private));
      await show(tester, userId: 'u_me', shareLink: link());

      await pressShare(tester);

      expect(warning(), findsNothing);
      expect(shared, ['g_catan']);
    });

    testWidgets("while the user's id isn't known, the game shares at once", (
      tester,
    ) async {
      serve(mine.copyWith(reach: Reach.private));
      await show(tester, shareLink: link());

      await pressShare(tester);

      expect(warning(), findsNothing);
      expect(shared, ['g_catan']);
    });

    testWidgets("the user's id is asked at the press", (tester) async {
      // Named only after the page was built, as a link to the page can
      // build it while the session is still opening.
      String? user;
      serve(mine.copyWith(reach: Reach.private));
      await show(tester, readUserId: () => user, shareLink: link());
      user = 'u_me';

      await pressShare(tester);

      expect(warning(), findsOneWidget);
      expect(shared, isEmpty);
    });

    testWidgets('leaving the page while the warning is open shares nothing', (
      tester,
    ) async {
      serve(mine.copyWith(reach: Reach.private));
      final showing = ValueNotifier<bool>(true);
      addTearDown(showing.dispose);
      await tester.pumpWidget(
        catalogApp(
          ValueListenableBuilder<bool>(
            valueListenable: showing,
            builder: (context, show, _) => show
                ? GameDetailScreen(
                    gameId: 'g_catan',
                    remote: remote,
                    userId: () => 'u_me',
                    shareLink: link(),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await pressShare(tester);
      expect(warning(), findsOneWidget);

      // The router takes the page, as the browser's Back does. The dialog
      // is on the root navigator, above it.
      showing.value = false;
      await tester.pumpAndSettle();
      await tester.tap(goOn());
      await tester.pumpAndSettle();

      expect(warning(), findsNothing);
      expect(shared, isEmpty);
    });

    testWidgets('a tap outside the warning shares nothing', (tester) async {
      serve(mine.copyWith(reach: Reach.private));
      await show(tester, userId: 'u_me', shareLink: link());
      await pressShare(tester);
      expect(warning(), findsOneWidget);

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(warning(), findsNothing);
      expect(shared, isEmpty);
    });

    testWidgets('opened by keyboard, focus lands on the item, the press '
        'returns it to the button, and Escape does too', (tester) async {
      serve(catan);
      await show(tester, shareLink: link());
      Focus.of(
        tester.element(
          find.descendant(of: menuButton(), matching: find.byType(Icon)),
        ),
      ).requestFocus();
      await tester.pump();
      expect(menuButtonFocused(tester), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(shareItem(), findsOneWidget);
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: shareItem(), matching: find.byType(Text)),
          ),
        ).hasPrimaryFocus,
        isTrue,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(shareItem(), findsNothing);
      expect(menuButtonFocused(tester), isTrue);
      expect(shared, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(shared, ['g_catan']);
      expect(shareItem(), findsNothing);
      expect(menuButtonFocused(tester), isTrue);
    });

    testWidgets('at 320 dp and 2.0 text, pushed, Back, Edit and More actions '
        'fit, and so do the menu and the warning', (tester) async {
      const view = Size(320, 640);
      useViewSize(tester, view);
      serve(mine.copyWith(reach: Reach.private));
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: view,
            textScaler: TextScaler.linear(2),
          ),
          child: catalogApp(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => GameDetailScreen(
                      gameId: 'g_catan',
                      remote: remote,
                      access: FakeCallerAccessRepository(
                        _mayUpdate(AccessExtent.all),
                      ),
                      userId: () => 'u_me',
                      onEdit: (_) async {},
                      shareLink: link(opensSheet: false),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byType(BackButton), findsOneWidget);
      expect(find.byKey(GameDetailScreen.editKey), findsOneWidget);
      expect(tester.getRect(menuButton()).right, lessThanOrEqualTo(view.width));
      // The app bar's title is still drawn whole on one line.
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Catan'),
      );
      final paragraph = tester.renderObject<RenderParagraph>(title);
      expect(paragraph.didExceedMaxLines, isFalse);
      final whole = TextPainter(
        text: TextSpan(text: 'Catan', style: paragraph.text.style),
        textDirection: TextDirection.ltr,
        textScaler: paragraph.textScaler,
      )..layout();
      addTearDown(whole.dispose);
      expect(paragraph.size.width, greaterThanOrEqualTo(whole.width));
      expect(tester.takeException(), isNull);

      await openMenu(tester);

      const window = Rect.fromLTWH(0, 0, 320, 640);
      final label = find.descendant(
        of: shareItem(),
        matching: find.text('Copy link'),
      );
      final labelRect = tester.getRect(label);
      expect(window.intersect(labelRect), labelRect);
      final item = tester.getRect(shareItem());
      expect(item.intersect(labelRect), labelRect);
      expect(item.height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);

      await tester.tap(shareItem());
      await tester.pumpAndSettle();

      expect(warning(), findsOneWidget);
      for (final text in [
        warning(),
        find.text("People who can't see it can't open the link."),
        find.text('Cancel'),
        find.descendant(of: goOn(), matching: find.text('Copy link')),
      ]) {
        final rect = tester.getRect(text);
        expect(window.intersect(rect), rect, reason: '$text');
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('accessibility audit', () {
    final steam = PlatformGame(
      id: 'pg_2',
      gameId: 'g_catan',
      platformId: 'plat_steam',
      platformName: 'Steam',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

    GameCollection owned(String platformGameId, GameMedium medium) =>
        GameCollection(
          id: 'e_${platformGameId}_${medium.name}',
          userId: 'u_1',
          platformGameId: platformGameId,
          medium: medium,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );

    GameDetailCollection watching(Stream<List<GameCollection>> stream) =>
        GameDetailCollection(
          watchOwned: (_) => stream,
          onAdd: (context, game, options, {platformGameId}) {},
          onOpenOwned: (context, items) {},
        );

    // Tabletop owned, Steam not: both chip kinds and the add button.
    GameDetailCollection owningTabletop() =>
        watching(Stream.value([owned('pg_1', GameMedium.physical)]));

    // The description and facts keep the page short of the fold at 390dp but
    // not at 320dp x 2.0, so the chips and the add button sit below it.
    void readyWithOwnership() {
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: [tabletop, steam]);
    }

    // The fetch is held, so the spinner never settles.
    auditScreen(
      'loading',
      pump: (tester, theme) async {
        final pending = Completer<GameWithPlatformGames>();
        addTearDown(
          () => pending.complete((
            game: catan,
            platformGames: const <PlatformGame>[],
          )),
        );
        remote.onFetchGame = (_) => pending.future;
        await show(tester, theme: theme, settle: false);
        await tester.pump();
        expect(find.byKey(GameDetailScreen.loadingKey), findsOneWidget);
      },
      settle: false,
    );

    auditScreen(
      'unavailable',
      pump: (tester, theme) async {
        remote.onFetchGame = (_) async =>
            throw const GameNotFoundException('404');
        await show(tester, theme: theme);
        expect(find.byKey(GameDetailScreen.unavailableKey), findsOneWidget);
      },
    );

    auditScreen(
      'failed with a retry',
      pump: (tester, theme) async {
        remote.onFetchGame = (_) async => throw unreachable();
        await show(tester, theme: theme, cache: FakeGamesCache());
        expect(find.byKey(GameDetailScreen.errorKey), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
      },
    );

    auditScreen(
      'ready, no collection',
      pump: (tester, theme) async {
        readyWithOwnership();
        await show(tester, theme: theme);
        expect(find.text('Trade, build, settle'), findsOneWidget);
        expect(find.byKey(GameDetailScreen.addKey), findsNothing);
        expect(
          find.byKey(GameDetailScreen.platformKey('pg_2')),
          findsOneWidget,
        );
      },
    );

    // Tabletop owned: the check only an owned platform draws, a chip of
    // each kind, and the button.
    Future<void> showOwning(WidgetTester tester, ThemeData theme) async {
      readyWithOwnership();
      await show(tester, theme: theme, collection: owningTabletop());
      expect(
        find.descendant(
          of: find.byKey(GameDetailScreen.platformKey('pg_1')),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.byKey(GameDetailScreen.addKey), findsOneWidget);
    }

    auditScreen('ready with ownership', pump: showOwning);

    auditScreen(
      'ready with ownership, scrolled to the end',
      pump: showOwning,
      arrange: scrollPageToEnd,
    );

    // The watch has not answered: plain chips, no check, no button.
    Future<void> showUnanswered(WidgetTester tester, ThemeData theme) async {
      final pending = StreamController<List<GameCollection>>();
      addTearDown(pending.close);
      readyWithOwnership();
      await show(tester, theme: theme, collection: watching(pending.stream));
      expect(find.byType(Chip), findsNWidgets(2));
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.byKey(GameDetailScreen.addKey), findsNothing);
    }

    auditScreen('ready, ownership not answered yet', pump: showUnanswered);

    auditScreen(
      'ready, ownership not answered yet, scrolled to the end',
      pump: showUnanswered,
      arrange: scrollPageToEnd,
    );

    // The watch failed: plain chips again, but the button offers everything.
    Future<void> showWatchFailed(WidgetTester tester, ThemeData theme) async {
      readyWithOwnership();
      await show(
        tester,
        theme: theme,
        collection: watching(
          Stream<List<GameCollection>>.error(StateError('the cache is gone')),
        ),
      );
      expect(find.byType(Chip), findsNWidgets(2));
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.byKey(GameDetailScreen.addKey), findsOneWidget);
    }

    auditScreen('ready, ownership failed', pump: showWatchFailed);

    auditScreen(
      'ready, ownership failed, scrolled to the end',
      pump: showWatchFailed,
      arrange: scrollPageToEnd,
    );

    // Everything owned in both mediums: a check on each chip, and no button.
    Future<void> showAllOwned(WidgetTester tester, ThemeData theme) async {
      readyWithOwnership();
      await show(
        tester,
        theme: theme,
        collection: watching(
          Stream.value([
            for (final id in ['pg_1', 'pg_2'])
              for (final medium in GameMedium.values) owned(id, medium),
          ]),
        ),
      );
      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsNWidgets(2));
      expect(find.byKey(GameDetailScreen.addKey), findsNothing);
    }

    auditScreen('ready, everything owned', pump: showAllOwned);

    auditScreen(
      'ready, everything owned, scrolled to the end',
      pump: showAllOwned,
      arrange: scrollPageToEnd,
    );

    auditScreen(
      'ready, with Edit (#1290)',
      pump: (tester, theme) async {
        readyWithOwnership();
        await show(
          tester,
          theme: theme,
          access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
          onEdit: (_) async {},
        );
        expect(find.byKey(GameDetailScreen.editKey), findsOneWidget);
      },
    );

    auditScreen(
      'from the cache, under the banner',
      pump: (tester, theme) async {
        remote.onFetchGame = (_) async => throw unreachable();
        await show(tester, theme: theme, cache: FakeGamesCache([catan]));
        expect(find.byKey(GameDetailScreen.fromCacheBannerKey), findsOneWidget);
        expect(find.text('Trade, build, settle'), findsOneWidget);
      },
    );

    // A game the user created that not everyone can see, with Edit beside
    // More actions (#1577).
    Future<void> showOwnPrivate(WidgetTester tester, ThemeData theme) async {
      remote.onFetchGame = (_) async => (
        game: catan.copyWith(createdById: 'u_me', reach: Reach.private),
        platformGames: [tabletop, steam],
      );
      await show(
        tester,
        theme: theme,
        userId: 'u_me',
        access: FakeCallerAccessRepository(_mayUpdate(AccessExtent.all)),
        onEdit: (_) async {},
        shareLink: BgeShareLink(
          opensSheet: false,
          share: (context, id) async {},
        ),
      );
      expect(find.byKey(GameDetailScreen.moreActionsKey), findsOneWidget);
    }

    auditScreen('ready, with More actions (#1577)', pump: showOwnPrivate);

    auditScreen(
      'ready, More actions open (#1577)',
      pump: showOwnPrivate,
      arrange: (tester) async {
        await tester.tap(find.byKey(GameDetailScreen.moreActionsKey));
        await tester.pumpAndSettle();
        expect(find.byKey(GameDetailScreen.shareKey), findsOneWidget);
      },
    );

    auditScreen(
      'ready, the share warning open (#1577)',
      pump: showOwnPrivate,
      arrange: (tester) async {
        await tester.tap(find.byKey(GameDetailScreen.moreActionsKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(GameDetailScreen.shareKey));
        await tester.pumpAndSettle();
        expect(find.byKey(GameDetailScreen.shareAnywayKey), findsOneWidget);
      },
    );
  });
}

/// A known answer with `update` on games as [extent], and `read` on them.
CallerAccess _mayUpdate(AccessExtent extent) => CallerAccess.known({
  ResourceType.game: ResourceAccess(
    create: AccessExtent.none,
    read: AccessExtent.all,
    update: extent,
    delete: AccessExtent.none,
    manage: AccessExtent.none,
  ),
});
