import 'package:app_shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

const String _events = HomeSectionIds.upcomingEvents;
const String _stats = HomeSectionIds.stats;
const String _newest = HomeSectionIds.newestGames;
const String _toPlay = HomeSectionIds.somethingToPlay;
const List<String> _known = HomeSectionIds.defaultOrder;
const _plugin = 'plugin.x.news';

final Set<String> _all = _known.toSet();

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

  group('homePageOrder (#1369)', () {
    test('no saved layout gives the default order, minus what is not '
        'available', () {
      expect(
        homePageOrder(saved: null, known: _known, available: _all),
        _known,
      );
      expect(
        homePageOrder(
          saved: null,
          known: _known,
          available: {_toPlay, _stats},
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
        homePageOrder(saved: saved, known: _known, available: _all),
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
        homePageOrder(saved: saved, known: _known, available: _all),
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
        homePageOrder(saved: saved, known: _known, available: _all),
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
        homePageOrder(saved: saved, known: _known, available: _all),
        [_toPlay, _events, _stats, _newest],
      );
    });

    test('a hidden one is not appended again', () {
      final saved = _layout(const [
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_events, hidden: true),
      ]);
      expect(
        homePageOrder(saved: saved, known: _known, available: _all),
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
        homePageOrder(saved: saved, known: _known, available: _all),
        [_newest, _events, _stats, _toPlay],
      );
    });

    test('a duplicate keeps its first entry, hidden or not', () {
      final saved = _layout(const [
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_newest),
      ]);
      expect(
        homePageOrder(saved: saved, known: _known, available: _all),
        [_events, _stats, _toPlay],
      );
    });

    test('a saved section that is not available is not drawn', () {
      final saved = _layout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events),
      ]);
      expect(
        homePageOrder(saved: saved, known: _known, available: {_events}),
        [_events],
      );
    });

    test('a known id that is not available is not appended', () {
      final saved = _layout(const [HomeLayoutEntry(_toPlay)]);
      expect(
        homePageOrder(
          saved: saved,
          known: _known,
          available: {_toPlay, _stats},
        ),
        [_toPlay, _stats],
      );
    });
  });

  group('homeEverySectionHidden (#1369)', () {
    final everyHidden = _layout([
      for (final id in _known) HomeLayoutEntry(id, hidden: true),
    ]);

    test('true when every available id is saved hidden', () {
      expect(
        homeEverySectionHidden(
          saved: everyHidden,
          known: _known,
          available: _all,
        ),
        isTrue,
      );
    });

    test('true when every available id is hidden, though others are shown', () {
      final saved = _layout(const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats, hidden: true),
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_toPlay, hidden: true),
      ]);
      expect(
        homeEverySectionHidden(
          saved: saved,
          known: _known,
          available: {_stats},
        ),
        isTrue,
      );
    });

    test('false when nothing is available, even with a saved layout', () {
      expect(
        homeEverySectionHidden(
          saved: everyHidden,
          known: _known,
          available: const {},
        ),
        isFalse,
      );
    });

    test('false with no saved layout', () {
      expect(
        homeEverySectionHidden(saved: null, known: _known, available: _all),
        isFalse,
      );
    });

    test('false while one is shown', () {
      final saved = _layout([
        for (final id in _known) HomeLayoutEntry(id, hidden: id != _newest),
      ]);
      expect(
        homeEverySectionHidden(saved: saved, known: _known, available: _all),
        isFalse,
      );
    });
  });

  group('homeEditorEntries (#1369)', () {
    test('no saved layout gives the available known ids, shown', () {
      expect(
        homeEditorEntries(saved: null, known: _known, available: _all),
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
            available: {_events, _toPlay},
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
        available: _all,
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
        homeEditorEntries(saved: saved, known: _known, available: _all),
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
        available: _all,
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
            available: {_toPlay, _stats},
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
      const available = {_events, _newest, _toPlay};
      final entries = homeEditorEntries(
        saved: saved,
        known: _known,
        available: available,
      );
      expect(_ids(entries), [_stats, _events, _newest, _toPlay]);

      final written = HomeLayout(removeHomeEntry(entries, _stats));
      expect(
        _ids(
          homeEditorEntries(
            saved: written,
            known: _known,
            available: available,
          ),
        ),
        [_events, _newest, _toPlay],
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
          moveHomeEntry(entries, _events, HomeEntryMove.down, available: _all),
        ),
        [_newest, _stats, _plugin, _events, _toPlay],
      );
    });

    test('up swaps with the previous shown, available entry, skipping hidden '
        'and unavailable ones', () {
      expect(
        _ids(
          moveHomeEntry(entries, _newest, HomeEntryMove.up, available: _all),
        ),
        [_newest, _stats, _plugin, _events, _toPlay],
      );
    });

    test('a plain neighbour swaps', () {
      expect(
        _ids(
          moveHomeEntry(entries, _newest, HomeEntryMove.down, available: _all),
        ),
        [_events, _stats, _plugin, _toPlay, _newest],
      );
    });

    test('returns the same list at either edge', () {
      expect(
        moveHomeEntry(entries, _events, HomeEntryMove.up, available: _all),
        same(entries),
      );
      expect(
        moveHomeEntry(entries, _toPlay, HomeEntryMove.down, available: _all),
        same(entries),
      );
    });

    test('an edge counts only shown, available entries', () {
      expect(
        moveHomeEntry(
          entries,
          _newest,
          HomeEntryMove.up,
          available: {_newest, _toPlay, _stats},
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
          available: _all,
        ),
        const [
          HomeLayoutEntry(_stats, settings: '2'),
          HomeLayoutEntry(_events, settings: '1'),
        ],
      );
    });
  });

  group('setHomeEntryHidden and removeHomeEntry (#1369)', () {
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

    test('removing keeps the others in order', () {
      expect(_ids(removeHomeEntry(entries, _plugin)), [
        _events,
        _stats,
        _newest,
      ]);
    });
  });
}
