import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:invites/invites.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// A row of no invite model at all, so the tests show [InvitePages] works
/// over any type through `idOf` alone. Its id is `key`, not `id`.
typedef _Row = ({String key, String status});

_Row _row(String key, [String status = 'open']) => (key: key, status: status);

PaginatedResult<_Row> _page(List<_Row> rows, {bool hasMore = false}) =>
    PaginatedResult(
      items: rows,
      meta: PaginationMeta(
        page: 1,
        limit: 2,
        total: rows.length,
        totalPages: 1,
        hasMore: hasMore,
      ),
    );

/// The rows named by each letter of [keys].
List<_Row> _rows(String keys) => keys.split('').map(_row).toList();

/// Lets every pending microtask and zero-delay timer run.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late List<FutureOr<PaginatedResult<_Row>>> answers;
  late List<int> pagesAsked;
  late List<(int, int)> asked;
  late InvitePages<_Row> pages;

  InvitePages<_Row> build({
    int maxPageSize = PartyInviteRemoteDataSource.maxPageSize,
  }) => InvitePages<_Row>(
    fetch: (page, limit) async {
      pagesAsked.add(page);
      asked.add((page, limit));
      return answers.removeAt(0);
    },
    idOf: (row) => row.key,
    pageSize: 2,
    maxPageSize: maxPageSize,
    logger: BgeLogger('test.invite_pages'),
  );

  setUp(() {
    answers = [];
    pagesAsked = [];
    asked = [];
    pages = build();
  });

  /// Shows [count] pages of two, by a load and the Mores after it, then
  /// forgets what was asked.
  Future<void> show(int count) async {
    for (var page = 0; page < count; page++) {
      final keys = 'abcdefgh'.substring(page * 2, page * 2 + 2);
      answers.add(_page(_rows(keys), hasMore: true));
    }
    await pages.load();
    for (var page = 1; page < count; page++) {
      await pages.more(() {});
    }
    expect(pages.rows, hasLength(count * 2));
    asked.clear();
  }

  test('load reads the first page into the rows', () async {
    answers.add(_page([_row('a'), _row('b')], hasMore: true));

    expect(await pages.load(), isTrue);

    expect(pages.rows, [_row('a'), _row('b')]);
    expect(pages.hasMore, isTrue);
    expect(pagesAsked, [1]);
  });

  test('settle replaces the row idOf names, and drops it once admits '
      'refuses it', () async {
    answers.add(_page([_row('a'), _row('b')]));
    await pages.load();

    final replaced = pages.settle(
      'a',
      _row('a', 'done'),
      pages.actionMark,
      admits: (_) => true,
    );
    expect(replaced, isFalse);
    expect(pages.rows, [_row('a', 'done'), _row('b')]);

    final dropped = pages.settle(
      'b',
      _row('b', 'done'),
      pages.actionMark,
      admits: (row) => row.status == 'open',
    );
    expect(dropped, isFalse);
    expect(pages.rows, [_row('a', 'done')]);
  });

  test('More leaves out rows already shown, matched by idOf', () async {
    answers
      ..add(_page([_row('a'), _row('b')], hasMore: true))
      ..add(_page([_row('b'), _row('c')]));
    await pages.load();

    var changes = 0;
    await pages.more(() => changes++);

    expect(pages.rows, [_row('a'), _row('b'), _row('c')]);
    expect(pages.hasMore, isFalse);
    expect(pagesAsked, [1, 2]);
    expect(changes, 2, reason: 'once as it starts, once as it ends');
  });

  group('a read after More (#835):', () {
    test('asks for every row shown at once, and More goes on from where it '
        'ends', () async {
      answers
        ..add(_page(_rows('ab'), hasMore: true))
        ..add(_page(_rows('cd'), hasMore: true))
        ..add(_page(_rows('abcd'), hasMore: true))
        ..add(_page(_rows('ef')));

      await pages.load();
      await pages.more(() {});
      await pages.load();

      expect(asked, [(1, 2), (2, 2), (1, 4)]);
      expect(pages.rows, _rows('abcd'));
      expect(pages.hasMore, isTrue);

      await pages.more(() {});

      expect(asked.last, (3, 2));
      expect(pages.rows, _rows('abcdef'));
    });

    test('rounds the rows shown up to whole pages', () async {
      await show(2);
      pages.settle(
        'd',
        _row('d', 'done'),
        pages.actionMark,
        admits: (_) => false,
      );
      answers.add(_page(_rows('abc')));

      await pages.load();

      expect(asked, [(1, 4)]);
    });

    test('past the largest page asks one request after another', () async {
      // 5 rounds down to 4: each limit is a whole number of pages, so that
      // the next request starts where the last one ended.
      for (final maxPageSize in [4, 5]) {
        pages = build(maxPageSize: maxPageSize);
        await show(3);
        answers
          ..add(_page(_rows('abcd'), hasMore: true))
          ..add(_page(_rows('efgh'), hasMore: true))
          ..add(_page(_rows('ij')));

        await pages.load();

        expect(asked, [(1, 4), (2, 4)], reason: '$maxPageSize');
        expect(pages.rows, _rows('abcdefgh'), reason: '$maxPageSize');

        await pages.more(() {});

        expect(asked.last, (5, 2), reason: '$maxPageSize');
      }
    });

    test('stops once the server has no more', () async {
      pages = build(maxPageSize: 4);
      await show(3);
      answers.add(_page(_rows('abc')));

      await pages.load();

      expect(asked, [(1, 4)]);
      expect(pages.rows, _rows('abc'));
      expect(pages.hasMore, isFalse);
    });

    test('shows a row a later request answers again once', () async {
      pages = build(maxPageSize: 2);
      await show(2);
      answers
        ..add(_page(_rows('ab'), hasMore: true))
        ..add(_page(_rows('bc')));

      await pages.load();

      expect(pages.rows, _rows('abc'));
    });

    test('a later read stops the one waiting, and its rows stand', () async {
      pages = build(maxPageSize: 2);
      await show(3);
      final held = Completer<PaginatedResult<_Row>>();
      answers
        ..add(_page(_rows('ab'), hasMore: true))
        ..add(held.future)
        ..add(_page(_rows('gh'), hasMore: true))
        ..add(_page(_rows('ij'), hasMore: true))
        ..add(_page(_rows('kl')));

      final first = pages.load();
      await _settle();
      expect(pages.rows, _rows('abcdef'), reason: 'nothing until it all is');
      final later = pages.load();

      expect(await later, isTrue);
      held.complete(_page(_rows('cd'), hasMore: true));
      expect(await first, isFalse);
      expect(pages.rows, _rows('ghijkl'));
      expect(asked, [(1, 2), (2, 2), (1, 2), (2, 2), (3, 2)]);
    });

    test('a later request failing fails the read', () async {
      pages = build(maxPageSize: 2);
      await show(2);
      final held = Completer<PaginatedResult<_Row>>();
      answers
        ..add(_page(_rows('ab'), hasMore: true))
        ..add(held.future);

      final read = expectLater(pages.load(), throwsStateError);
      await _settle();
      held.completeError(StateError('down'));
      await read;

      expect(pages.rows, isNull);
    });

    test('with no rows shown asks for one page', () async {
      await show(2);
      pages.clear();
      answers
        ..add(_page(const []))
        ..add(_page(const []));

      await pages.load();
      await pages.load();

      expect(asked, [(1, 2), (1, 2)]);
    });

    test('refuses a largest page smaller than a page', () {
      expect(() => build(maxPageSize: 1), throwsA(isA<AssertionError>()));
    });
  });

  group('a read that may keep the rows shown (#1229):', () {
    bool unreachable(Object error) => error is StateError;

    /// A read, keeping the rows on a [StateError], whose one request answers
    /// when the test says.
    (Future<bool>, Completer<PaginatedResult<_Row>>) heldRead() {
      final held = Completer<PaginatedResult<_Row>>();
      answers.add(held.future);
      return (pages.load(keepsRowsOn: unreachable), held);
    }

    /// Fails [read] with [error], and waits for it to have thrown.
    Future<void> fail(
      Future<bool> read,
      Completer<PaginatedResult<_Row>> held,
      Object error,
    ) async {
      final thrown = expectLater(read, throwsA(same(error)));
      await _settle();
      held.completeError(error);
      await thrown;
    }

    test('keeps them, and More goes on from there', () async {
      await show(2);
      final (read, held) = heldRead();

      await fail(read, held, StateError('down'));

      expect(pages.rows, _rows('abcd'));
      expect(pages.hasMore, isTrue);
      expect(pages.reading, isFalse);
      answers.add(_page(_rows('ef')));
      await pages.more(() {});
      expect(asked.last, (3, 2));
      expect(pages.rows, _rows('abcdef'));
    });

    test('forgets them on a failure it is not to keep them on', () async {
      await show(2);
      final (read, held) = heldRead();

      await fail(read, held, ArgumentError('refused'));

      expect(pages.rows, isNull);
    });

    test('keeps them whole when a later request fails', () async {
      pages = build(maxPageSize: 2);
      await show(2);
      final held = Completer<PaginatedResult<_Row>>();
      answers
        ..add(_page(_rows('xy'), hasMore: true))
        ..add(held.future);

      await fail(
        pages.load(keepsRowsOn: unreachable),
        held,
        StateError('down'),
      );

      expect(pages.rows, _rows('abcd'));
    });

    test('a More asked for during it is still to be sent', () async {
      await show(2);
      final (read, held) = heldRead();
      await pages.more(() {});
      expect(pages.moreWaiting, isTrue);

      await fail(read, held, StateError('down'));

      expect(pages.moreWaiting, isTrue);
      answers.add(_page(_rows('ef')));
      await pages.more(() {});
      expect(pages.moreWaiting, isFalse);
      expect(pages.loadingMore, isFalse);
      expect(pages.rows, _rows('abcdef'));
    });

    test(
      'a More out as it began is dropped, and can be asked for again',
      () async {
        await show(2);
        final out = Completer<PaginatedResult<_Row>>();
        answers.add(out.future);
        final more = pages.more(() {});
        final (read, held) = heldRead();

        await fail(read, held, StateError('down'));
        out.complete(_page(_rows('ef')));
        await more;

        expect(pages.loadingMore, isFalse);
        expect(pages.rows, _rows('abcd'));
        answers.add(_page(_rows('ef')));
        await pages.more(() {});
        expect(asked.last, (3, 2));
        expect(pages.rows, _rows('abcdef'));
      },
    );

    test('a More that added nothing is still moved past', () async {
      await show(2);
      answers.add(_page(_rows('cd'), hasMore: true));
      await pages.more(() {});
      final (read, held) = heldRead();

      await fail(read, held, StateError('down'));
      answers.add(_page(_rows('gh')));
      await pages.more(() {});

      expect(asked.last, (4, 2));
    });

    test(
      'overtaken, its failure is dropped and the later read decides',
      () async {
        await show(2);
        final (first, held) = heldRead();
        answers.add(_page(_rows('xy')));

        expect(await pages.load(), isTrue);
        held.completeError(StateError('down'));

        expect(await first, isFalse);
        expect(pages.rows, _rows('xy'));
      },
    );
  });
}
