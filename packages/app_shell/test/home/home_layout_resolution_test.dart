import 'package:app_shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

const String _events = HomeSectionIds.upcomingEvents;
const String _stats = HomeSectionIds.stats;
const String _newest = HomeSectionIds.newestGames;
const String _toPlay = HomeSectionIds.somethingToPlay;
const List<String> _known = HomeSectionIds.defaultOrder;
const _plugin = 'plugin.x.news';

final HomeSectionAccess _all = HomeSectionAccess(_known.toSet());

HomeLayout _layout(List<HomeLayoutEntry> entries) => HomeLayout(entries);

List<String> _ids(List<HomeLayoutEntry> entries) => [
  for (final entry in entries) entry.id,
];

void main() {
  test('the default order is events, stats, newest games, something to '
      'play', () {
    expect(_known, [
      'core.upcoming_events',
      'core.stats',
      'core.newest_games',
      'core.something_to_play',
    ]);
  });

  group('homePageEntries (#1369)', () {
    test('no saved layout gives the default order, minus what is not '
        'available', () {
      expect(
        _ids(homePageEntries(saved: null, known: _known, access: _all)),
        _known,
      );
      expect(
        _ids(
          homePageEntries(
            saved: null,
            known: _known,
            access: const HomeSectionAccess({_toPlay, _stats}),
          ),
        ),
        [_stats, _toPlay],
      );
    });

    test('a saved order is honoured', () {
      final saved = _layout(const [
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_newest),
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        [_toPlay, _newest, _stats, _events],
      );
    });

    test('a hidden entry is not drawn', () {
      final saved = _layout(const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats, hidden: true),
        HomeLayoutEntry(_newest),
        HomeLayoutEntry(_toPlay),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        [_events, _newest, _toPlay],
      );
    });

    test('an unknown id is not drawn', () {
      final saved = _layout(const [
        HomeLayoutEntry(_plugin),
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_newest),
        HomeLayoutEntry(_toPlay),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        _known,
      );
    });

    test('a known id the saved layout never listed is appended at the end, '
        'shown', () {
      final saved = _layout(const [
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_events),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        [_toPlay, _events, _stats, _newest],
      );
    });

    test('a hidden one is not appended again', () {
      final saved = _layout(const [
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_events, hidden: true),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        [_toPlay, _stats, _newest],
      );
    });

    test('a duplicate id is drawn once, where its first entry is', () {
      final saved = _layout(const [
        HomeLayoutEntry(_newest),
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_newest),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        [_newest, _events, _stats, _toPlay],
      );
    });

    test('a duplicate keeps its first entry, hidden or not', () {
      final saved = _layout(const [
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_newest),
      ]);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: _all)),
        [_events, _stats, _toPlay],
      );
    });

    test('a saved section that is not available is not drawn', () {
      final saved = _layout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events),
      ]);
      expect(
        _ids(
          homePageEntries(
            saved: saved,
            known: _known,
            access: const HomeSectionAccess({_events}),
          ),
        ),
        [_events],
      );
    });

    test('a known id that is not available is not appended', () {
      final saved = _layout(const [HomeLayoutEntry(_toPlay)]);
      expect(
        _ids(
          homePageEntries(
            saved: saved,
            known: _known,
            access: const HomeSectionAccess({_toPlay, _stats}),
          ),
        ),
        [_toPlay, _stats],
      );
    });
  });

  group('homePageEntries with settings (#1480)', () {
    test('a saved entry comes with its settings, an appended one with '
        'none', () {
      final saved = _layout(const [
        HomeLayoutEntry(_toPlay, settings: '{"count":15}'),
        HomeLayoutEntry(_events),
      ]);
      expect(
        homePageEntries(saved: saved, known: _known, access: _all),
        const [
          HomeLayoutEntry(_toPlay, settings: '{"count":15}'),
          HomeLayoutEntry(_events),
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_newest),
        ],
      );
    });

    test('a default entry comes with none', () {
      expect(homePageEntries(saved: null, known: _known, access: _all), [
        for (final id in _known) HomeLayoutEntry(id),
      ]);
    });
  });

  group('HomeSectionAccess', () {
    test('draws an entry whose id it holds', () {
      const access = HomeSectionAccess({_stats});

      expect(access.draws(const HomeLayoutEntry(_stats)), isTrue);
      expect(access.draws(const HomeLayoutEntry(_plugin)), isFalse);
      expect(access.isEmpty, isFalse);
      expect(const HomeSectionAccess({}).isEmpty, isTrue);
    });

    test('equal by value, whatever the order', () {
      final a = HomeSectionAccess(_known.toSet());
      final b = HomeSectionAccess(_known.reversed.toSet());

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(const HomeSectionAccess({_stats})));
    });
  });

  group('homeEmptied (#1369, #1371)', () {
    final everyHidden = _layout([
      for (final id in _known) HomeLayoutEntry(id, hidden: true),
    ]);

    HomeEmptied? emptied(
      HomeLayout? own, {
      HomeLayout? serverDefault,
      HomeSectionAccess? access,
    }) => homeEmptied(
      layouts: HomeLayouts(own: own, serverDefault: serverDefault),
      known: _known,
      access: access ?? _all,
    );

    test('by the user when every available id is saved hidden', () {
      expect(emptied(everyHidden), HomeEmptied.byUser);
    });

    test('by the default when a user with no layout follows one that hides '
        'every available id', () {
      expect(
        emptied(null, serverDefault: everyHidden),
        HomeEmptied.byDefault,
      );
    });

    test("a user's own layout decides, whatever the default does", () {
      final shown = _layout(const [HomeLayoutEntry(_events)]);
      expect(emptied(everyHidden, serverDefault: shown), HomeEmptied.byUser);
      expect(emptied(shown, serverDefault: everyHidden), isNull);
    });

    test('by the user when every available id is hidden, though others are '
        'shown', () {
      final saved = _layout(const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats, hidden: true),
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_toPlay, hidden: true),
      ]);
      expect(
        emptied(saved, access: const HomeSectionAccess({_stats})),
        HomeEmptied.byUser,
      );
    });

    test('by no one when nothing is available, even with a saved layout', () {
      expect(emptied(everyHidden, access: const HomeSectionAccess({})), isNull);
    });

    test('by no one with no layout at all', () {
      expect(emptied(null), isNull);
    });

    test('by no one while one is shown', () {
      final saved = _layout([
        for (final id in _known) HomeLayoutEntry(id, hidden: id != _newest),
      ]);
      expect(emptied(saved), isNull);
    });
  });

  group('added shelves (#1481)', () {
    const households = '{"shows":"households_random"}';
    const server = '{"shows":"server_random"}';
    const shelf = HomeLayoutEntry('core.shelf_a', settings: households);
    final access = HomeSectionAccess(
      _known.toSet(),
      shelfSources: const {HomeShelfSource.householdsRandom},
    );

    test('one whose source may be read is drawn where it was put', () {
      final saved = _layout(const [HomeLayoutEntry(_stats), shelf]);

      expect(access.draws(shelf), isTrue);
      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: access)),
        [_stats, 'core.shelf_a', _events, _newest, _toPlay],
      );
    });

    for (final (why, settings) in [
      ('unknown', '{"shows":"wishlist"}'),
      ('missing', '{"count":5}'),
      ('not one the session may read', server),
      ('unreadable', 'nope'),
    ]) {
      test('one whose source is $why is kept and not drawn', () {
        final entry = HomeLayoutEntry('core.shelf_a', settings: settings);
        final saved = _layout([entry]);

        expect(access.draws(entry), isFalse);
        expect(
          _ids(homePageEntries(saved: saved, known: _known, access: access)),
          _known,
        );
        expect(
          homeEditorEntries(saved: saved, known: _known, access: access),
          contains(entry),
        );
      });
    }

    test('one with no settings is not drawn', () {
      expect(access.draws(const HomeLayoutEntry('core.shelf_a')), isFalse);
    });

    test("a section that isn't an added shelf isn't drawn for its "
        'settings', () {
      expect(
        access.draws(const HomeLayoutEntry(_plugin, settings: households)),
        isFalse,
      );
    });

    test('access is equal by its sources too', () {
      final a = HomeSectionAccess(
        _known.toSet(),
        shelfSources: const {HomeShelfSource.householdsRandom},
      );

      expect(a, access);
      expect(a.hashCode, access.hashCode);
      expect(a, isNot(_all));
    });

    test('there is something to draw with a source to add a shelf of', () {
      expect(
        const HomeSectionAccess(
          {},
          shelfSources: {HomeShelfSource.householdsRandom},
        ).isEmpty,
        isFalse,
      );
    });

    test('the count takes in hidden ones, and no other section', () {
      expect(
        homeAddedShelfCount(const [
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_plugin),
          shelf,
          HomeLayoutEntry('core.shelf_b', hidden: true),
        ]),
        2,
      );
      expect(homeAddedShelfCount(const []), 0);
    });

    test('a shelf is added at the end', () {
      const entries = [HomeLayoutEntry(_stats), HomeLayoutEntry(_events)];

      expect(addHomeShelf(entries, shelf), [...entries, shelf]);
      expect(entries, hasLength(2));
    });

    test('a layout holding more than a user may add draws them all', () {
      final saved = _layout([
        for (var n = 0; n < 12; n++)
          HomeLayoutEntry('core.shelf_$n', settings: households),
      ]);

      expect(
        _ids(homePageEntries(saved: saved, known: _known, access: access))
            .where(HomeSectionIds.isAddedShelf),
        hasLength(12),
      );
    });

    test('a removed one does not come back', () {
      final entries = homeEditorEntries(
        saved: _layout(const [HomeLayoutEntry(_stats), shelf]),
        known: _known,
        access: access,
      );
      final written = HomeLayout(removeHomeEntry(entries, 'core.shelf_a'));

      expect(
        _ids(homePageEntries(saved: written, known: _known, access: access)),
        isNot(contains('core.shelf_a')),
      );
      expect(
        _ids(homeEditorEntries(saved: written, known: _known, access: access)),
        isNot(contains('core.shelf_a')),
      );
    });

    group('every section hidden', () {
      bool hidden(List<HomeLayoutEntry> entries, HomeSectionAccess access) =>
          homeEmptied(
            layouts: HomeLayouts(own: _layout(entries)),
            known: _known,
            access: access,
          ) !=
          null;
      final builtInHidden = [
        for (final id in _known) HomeLayoutEntry(id, hidden: true),
      ];
      const shelvesOnly = HomeSectionAccess(
        {},
        shelfSources: {HomeShelfSource.householdsRandom},
      );

      test('counts added shelves with the built-in sections', () {
        expect(
          hidden([...builtInHidden, shelf.copyWith(hidden: true)], access),
          isTrue,
        );
        expect(hidden([...builtInHidden, shelf], access), isFalse);
      });

      test('true over a hidden shelf that is all there is to draw', () {
        expect(hidden([shelf.copyWith(hidden: true)], shelvesOnly), isTrue);
      });

      test('false when the layout holds nothing drawable that was hidden', () {
        expect(
          hidden(const [HomeLayoutEntry(_plugin)], shelvesOnly),
          isFalse,
        );
        expect(
          hidden(
            const [HomeLayoutEntry(_plugin, hidden: true)],
            shelvesOnly,
          ),
          isFalse,
        );
        expect(hidden(const [], shelvesOnly), isFalse);
      });

      test('false over a hidden shelf that may not be read', () {
        expect(
          hidden(
            const [
              HomeLayoutEntry(
                'core.shelf_a',
                hidden: true,
                settings: server,
              ),
            ],
            shelvesOnly,
          ),
          isFalse,
        );
      });
    });
  });

  group('homeEditorEntries (#1369)', () {
    test('no saved layout gives the available known ids, shown', () {
      expect(
        homeEditorEntries(saved: null, known: _known, access: _all),
        [for (final id in _known) HomeLayoutEntry(id)],
      );
    });

    test('a known id that is not available is not offered with no saved '
        'layout', () {
      expect(
        _ids(
          homeEditorEntries(
            saved: null,
            known: _known,
            access: const HomeSectionAccess({_events, _toPlay}),
          ),
        ),
        [_events, _toPlay],
      );
    });

    test('an unknown id stays in the editor entries', () {
      final saved = _layout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_plugin, settings: '{"a":1}'),
      ]);
      final entries = homeEditorEntries(
        saved: saved,
        known: _known,
        access: _all,
      );
      expect(_ids(entries), [_stats, _plugin, _events, _newest, _toPlay]);
      expect(entries[1].settings, '{"a":1}');
    });

    test('a known id the saved layout never listed is appended, shown; a '
        'hidden one keeps its place', () {
      final saved = _layout(const [
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_events, hidden: true),
      ]);
      expect(
        homeEditorEntries(saved: saved, known: _known, access: _all),
        const [
          HomeLayoutEntry(_toPlay),
          HomeLayoutEntry(_events, hidden: true),
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_newest),
        ],
      );
    });

    test('a duplicate id keeps its first entry', () {
      final saved = _layout(const [
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_newest),
      ]);
      final entries = homeEditorEntries(
        saved: saved,
        known: _known,
        access: _all,
      );
      expect(_ids(entries), [_newest, _events, _stats, _toPlay]);
      expect(entries.first.hidden, isTrue);
    });

    test('a known id that is not available is not appended to a saved '
        'layout', () {
      final saved = _layout(const [HomeLayoutEntry(_toPlay)]);
      expect(
        _ids(
          homeEditorEntries(
            saved: saved,
            known: _known,
            access: const HomeSectionAccess({_toPlay, _stats}),
          ),
        ),
        [_toPlay, _stats],
      );
    });

    test('a saved entry no longer available stays, and once removed and '
        'written, does not come back', () {
      final saved = _layout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events),
      ]);
      const access = HomeSectionAccess({_events, _newest, _toPlay});
      final entries = homeEditorEntries(
        saved: saved,
        known: _known,
        access: access,
      );
      expect(_ids(entries), [_stats, _events, _newest, _toPlay]);

      final written = HomeLayout(removeHomeEntry(entries, _stats));
      expect(
        _ids(
          homeEditorEntries(
            saved: written,
            known: _known,
            access: access,
          ),
        ),
        [_events, _newest, _toPlay],
      );
    });
  });

  group('what is saved of the rows (#1371)', () {
    /// [count] entries this app can't draw.
    List<HomeLayoutEntry> foreign(int count) => [
      for (var i = 0; i < count; i++) HomeLayoutEntry('plugin.p.s$i'),
    ];

    const shelf = HomeLayoutEntry('${HomeSectionIds.addedShelfPrefix}0');

    /// The rows of a user whose saved layout is [basis].
    List<HomeLayoutEntry> rowsOf(List<HomeLayoutEntry> basis) =>
        homeEditorEntries(
          saved: HomeLayout(basis),
          known: _known,
          access: _all,
        );

    List<HomeLayoutEntry> toSave(
      List<HomeLayoutEntry> rows, {
      required List<HomeLayoutEntry> basis,
    }) => homeEntriesToSave(rows, basis: HomeLayout(basis), known: _known);

    bool hasRoom(List<HomeLayoutEntry> basis) => homeHasRoom(
      rowsOf(basis),
      basis: HomeLayout(basis),
      known: _known,
    );

    test('up to 100, every row, those the layout never listed included', () {
      final basis = foreign(96);
      final rows = rowsOf(basis);
      expect(rows, hasLength(100));

      expect(toSave(rows, basis: basis), rows);
      expect(
        homeEntriesToSave(
          rowsOf(const []),
          basis: null,
          known: _known,
        ),
        rowsOf(const []),
      );
    });

    test('past 100, built-in sections the layout never listed are left out, '
        'the last first, until 100 are left', () {
      final basis = foreign(98);

      expect(toSave(rowsOf(basis), basis: basis), [
        ...basis,
        const HomeLayoutEntry(_events),
        const HomeLayoutEntry(_stats),
      ]);
    });

    test('a built-in section the layout lists is never left out, though it is '
        'last', () {
      final basis = [
        ...foreign(97),
        const HomeLayoutEntry(_toPlay),
        const HomeLayoutEntry(_newest, hidden: true),
        const HomeLayoutEntry(_stats),
      ];
      expect(_ids(rowsOf(basis)).last, _events);

      expect(toSave(rowsOf(basis), basis: basis), basis);
    });

    test('moving one of those left out up puts it in the place of the one it '
        'passed', () {
      final basis = foreign(99);
      final moved = moveHomeEntry(
        rowsOf(basis),
        _stats,
        HomeEntryMove.up,
        access: _all,
      );

      expect(toSave(moved, basis: basis), [
        ...basis,
        const HomeLayoutEntry(_stats),
      ]);
    });

    test('nothing else is left out, so what has no room comes back too '
        'long', () {
      final basis = [
        ...foreign(96),
        for (final id in _known) HomeLayoutEntry(id),
      ];
      final rows = [...rowsOf(basis), shelf];

      expect(toSave(rows, basis: basis), rows);
    });

    test('there is room for another until 100 have to stay', () {
      expect(hasRoom(foreign(99)), isTrue);
      expect(hasRoom(foreign(100)), isFalse);
      expect(
        hasRoom([...foreign(99), const HomeLayoutEntry(_stats)]),
        isFalse,
      );
      expect(
        homeHasRoom(rowsOf(const []), basis: null, known: _known),
        isTrue,
      );
    });
  });

  group('homeShelvesLost (#1371)', () {
    String id(int i) => '${HomeSectionIds.addedShelfPrefix}$i';
    final entries = [
      HomeLayoutEntry(id(0), settings: '{"count":5}'),
      HomeLayoutEntry(id(1), hidden: true),
      const HomeLayoutEntry(_stats),
      const HomeLayoutEntry(_plugin),
      HomeLayoutEntry(id(2)),
    ];

    test('counts every shelf with no default, hidden ones included', () {
      expect(homeShelvesLost(entries, serverDefault: null), 3);
    });

    test('leaves out the ones the default holds, whatever became of them '
        'since', () {
      expect(
        homeShelvesLost(
          entries,
          serverDefault: _layout([
            HomeLayoutEntry(id(1)),
            HomeLayoutEntry(id(0), hidden: true),
            HomeLayoutEntry(id(7)),
          ]),
        ),
        1,
      );
    });

    test('is none when the default holds them all', () {
      expect(
        homeShelvesLost(entries, serverDefault: _layout(entries)),
        0,
      );
    });
  });

  group('moveHomeEntry (#1369)', () {
    const entries = [
      HomeLayoutEntry(_events),
      HomeLayoutEntry(_stats, hidden: true),
      HomeLayoutEntry(_plugin),
      HomeLayoutEntry(_newest),
      HomeLayoutEntry(_toPlay),
    ];

    test('down swaps with the next shown, available entry, skipping hidden '
        'and unavailable ones', () {
      expect(
        _ids(
          moveHomeEntry(entries, _events, HomeEntryMove.down, access: _all),
        ),
        [_newest, _stats, _plugin, _events, _toPlay],
      );
    });

    test('up swaps with the previous shown, available entry, skipping hidden '
        'and unavailable ones', () {
      expect(
        _ids(
          moveHomeEntry(entries, _newest, HomeEntryMove.up, access: _all),
        ),
        [_newest, _stats, _plugin, _events, _toPlay],
      );
    });

    test('a plain neighbour swaps', () {
      expect(
        _ids(
          moveHomeEntry(entries, _newest, HomeEntryMove.down, access: _all),
        ),
        [_events, _stats, _plugin, _toPlay, _newest],
      );
    });

    test('returns the same list at either edge', () {
      expect(
        moveHomeEntry(entries, _events, HomeEntryMove.up, access: _all),
        same(entries),
      );
      expect(
        moveHomeEntry(entries, _toPlay, HomeEntryMove.down, access: _all),
        same(entries),
      );
    });

    test('an edge counts only shown, available entries', () {
      expect(
        moveHomeEntry(
          entries,
          _newest,
          HomeEntryMove.up,
          access: const HomeSectionAccess({_newest, _toPlay, _stats}),
        ),
        same(entries),
      );
    });

    test('keeps hidden settings and flags as they were', () {
      const withSettings = [
        HomeLayoutEntry(_events, settings: '1'),
        HomeLayoutEntry(_stats, settings: '2'),
      ];
      expect(
        moveHomeEntry(
          withSettings,
          _events,
          HomeEntryMove.down,
          access: _all,
        ),
        const [
          HomeLayoutEntry(_stats, settings: '2'),
          HomeLayoutEntry(_events, settings: '1'),
        ],
      );
    });
  });

  group('setHomeEntryHidden, setHomeEntrySettings and removeHomeEntry '
      '(#1369)', () {
    const entries = [
      HomeLayoutEntry(_events),
      HomeLayoutEntry(_stats),
      HomeLayoutEntry(_plugin),
      HomeLayoutEntry(_newest),
    ];

    test('hiding and showing keep the order', () {
      final hidden = setHomeEntryHidden(entries, _stats, hidden: true);
      expect(hidden, const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats, hidden: true),
        HomeLayoutEntry(_plugin),
        HomeLayoutEntry(_newest),
      ]);
      expect(setHomeEntryHidden(hidden, _stats, hidden: false), entries);
    });

    test('new settings go to that entry alone, in its place', () {
      expect(setHomeEntrySettings(entries, _stats, '{"count":5}'), const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats, settings: '{"count":5}'),
        HomeLayoutEntry(_plugin),
        HomeLayoutEntry(_newest),
      ]);
    });

    test('removing keeps the others in order', () {
      expect(_ids(removeHomeEntry(entries, _plugin)), [
        _events,
        _stats,
        _newest,
      ]);
    });
  });
}
