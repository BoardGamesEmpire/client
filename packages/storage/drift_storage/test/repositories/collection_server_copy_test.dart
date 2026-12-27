import 'dart:convert';

import 'package:drift_storage/src/repositories/collection_server_copy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

GameCollection _entry({
  int quantity = 1,
  DateTime? deletedAt,
  bool isDirty = false,
  bool isLocalOnly = false,
}) => GameCollection(
  id: 'gc-server',
  userId: 'user-abc',
  platformGameId: 'pg-1',
  medium: GameMedium.physical,
  quantity: quantity,
  deletedAt: deletedAt,
  isDirty: isDirty,
  isLocalOnly: isLocalOnly,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026, 2),
);

CollectionCopy _copy(String id, {String? key}) => CollectionCopy(
  id: id,
  createdAt: DateTime.utc(2026),
  clientRequestId: key,
);

/// The JSON [copy] stores, as a map to change before decoding.
Map<String, dynamic> _stored(CollectionServerCopy copy) =>
    jsonDecode(copy.encode()) as Map<String, dynamic>;

/// The server's last copy of an entry, as a row with queued changes keeps it
/// (#548): what it writes, and that nothing it is handed makes it throw.
void main() {
  group('round trip', () {
    test('keeps an entry whose every optional field is null', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(quantity: 0),
          copies: const [],
        ),
      );

      expect(CollectionServerCopy.decode(copy.encode()), copy);
    });

    test('keeps every field of an entry and its copies, with and without a '
        'key, and the superseded ids', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(quantity: 2).copyWith(
            rating: 8,
            playCount: 3,
            playAgain: true,
            favorite: false,
            comment: 'Kept',
            lastPlayed: DateTime.utc(2026, 5, 6, 7, 8, 9, 10, 11),
            lastUpdated: DateTime.utc(2026, 6),
          ),
          copies: [
            CollectionCopy(
              id: 's1',
              release: const CopyRelease(
                id: 'rel-1',
                editionName: 'Second edition',
                releaseYear: 2017,
              ),
              condition: GameCondition.veryGood,
              acquiredOn: PartialDate.month(2019, 3),
              acquiredFrom: 'A friend',
              pricePaid: const Money(amount: 4999, currency: 'USD'),
              currentValue: const Money(amount: 12000, currency: 'JPY'),
              note: 'First *game* night',
              createdAt: DateTime.utc(2026, 1, 2),
              clientRequestId: 'k1',
            ),
            _copy('s2'),
          ],
        ),
        superseded: const {'sq-2', 'sq-1'},
      );

      final decoded = CollectionServerCopy.decode(copy.encode());

      expect(decoded, copy);
      expect(decoded!.snapshot.copies.map((copy) => copy.clientRequestId), [
        'k1',
        null,
      ]);
    });

    test('keeps a tombstone', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(quantity: 0, deletedAt: DateTime.utc(2026, 3)),
          copies: const [],
        ),
        superseded: const {'sq-1'},
      );

      expect(CollectionServerCopy.decode(copy.encode()), copy);
    });
  });

  group('encode', () {
    test('stores the shape the column holds, with the superseded ids '
        'sorted', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(),
          copies: [_copy('s1', key: 'k1')],
        ),
        superseded: const {'sq-9', 'sq-10', 'sq-1'},
      );

      final stored = _stored(copy);

      expect(stored.keys, unorderedEquals(['entry', 'copies', 'superseded']));
      expect(stored['entry'], _entry().toJson());
      expect(stored['copies'], [
        {..._copy('s1').toJson(), 'clientRequestId': 'k1'},
      ]);
      expect(stored['superseded'], ['sq-1', 'sq-10', 'sq-9']);
    });

    test('writes the entry as the server has it: neither dirty nor '
        'local-only', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(isDirty: true, isLocalOnly: true),
          copies: [_copy('s1').copyWith(isLocalOnly: true)],
        ),
      );

      final decoded = CollectionServerCopy.decode(copy.encode())!;

      expect(decoded.snapshot.entry, _entry());
      expect(decoded.snapshot.copies, [_copy('s1')]);
    });

    test('leaves out a copy that is removed or taken back: only owned copies '
        'are kept', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(),
          copies: [
            _copy('s1'),
            _copy('s2', key: 'k2').copyWith(removedAt: DateTime.utc(2026, 4)),
            _copy('s3').copyWith(retractedAt: DateTime.utc(2026, 4)),
          ],
        ),
      );

      final decoded = CollectionServerCopy.decode(copy.encode())!;

      expect(decoded.snapshot.copies, [_copy('s1')]);
    });
  });

  group('decode', () {
    final valid = CollectionServerCopy(
      snapshot: CollectionEntrySnapshot(
        entry: _entry(),
        copies: [_copy('s1', key: 'k1')],
      ),
      superseded: const {'sq-1'},
    );

    test('reads null as no recorded copy', () {
      expect(CollectionServerCopy.decode(null), isNull);
    });

    test('reads an entry with a medium from a newer build as none, without '
        'throwing', () {
      final stored = _stored(valid);
      (stored['entry'] as Map<String, dynamic>)['medium'] = 'Hologram';

      expect(CollectionServerCopy.decode(jsonEncode(stored)), isNull);
    });

    test('reads a copy with a condition from a newer build as one with no '
        'condition, as the model reads any copy', () {
      final stored = _stored(valid);
      ((stored['copies'] as List).single as Map<String, dynamic>)['condition'] =
          'Mint';

      final decoded = CollectionServerCopy.decode(jsonEncode(stored));

      expect(decoded, valid);
      expect(decoded!.snapshot.copies.single.condition, isNull);
    });

    test('server copy without reach decodes as unknown (#264)', () {
      final stored = _stored(valid);
      (stored['entry'] as Map<String, dynamic>).remove('reach');

      final decoded = CollectionServerCopy.decode(jsonEncode(stored));

      expect(decoded, valid);
      expect(decoded!.snapshot.entry.reach, Reach.unknown);
    });

    test('reads a reach from a newer build as unknown, keeping the rest '
        '(#264)', () {
      final stored = _stored(valid);
      (stored['entry'] as Map<String, dynamic>)['reach'] = 'Galaxy';

      final decoded = CollectionServerCopy.decode(jsonEncode(stored));

      expect(decoded, valid);
    });

    test('keeps the reach the server named (#264)', () {
      final copy = CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry().copyWith(reach: Reach.extendedNetwork),
          copies: [_copy('s1')],
        ),
      );

      final storedEntry = _stored(copy)['entry'] as Map<String, dynamic>;
      expect(storedEntry['reach'], 'ExtendedNetwork');
      expect(CollectionServerCopy.decode(copy.encode()), copy);
    });

    test('reads what is not JSON as none', () {
      expect(CollectionServerCopy.decode('not json {'), isNull);
      expect(CollectionServerCopy.decode(''), isNull);
    });

    test('reads JSON that is not an object as none', () {
      expect(CollectionServerCopy.decode('[]'), isNull);
      expect(CollectionServerCopy.decode('"entry"'), isNull);
    });

    for (final field in ['entry', 'copies', 'superseded']) {
      test('reads a value with no "$field" as none', () {
        final stored = _stored(valid)..remove(field);

        expect(CollectionServerCopy.decode(jsonEncode(stored)), isNull);
      });
    }

    test('reads an entry missing a required field as none', () {
      final stored = _stored(valid);
      (stored['entry'] as Map<String, dynamic>).remove('userId');

      expect(CollectionServerCopy.decode(jsonEncode(stored)), isNull);
    });

    test('reads a copy with no id, or a key that is not a string, as '
        'none', () {
      final noId = _stored(valid);
      ((noId['copies'] as List).single as Map<String, dynamic>).remove('id');
      final numericKey = _stored(valid);
      ((numericKey['copies'] as List).single
              as Map<String, dynamic>)['clientRequestId'] =
          7;

      expect(CollectionServerCopy.decode(jsonEncode(noId)), isNull);
      expect(CollectionServerCopy.decode(jsonEncode(numericKey)), isNull);
    });

    test('reads a superseded id that is not a string as none', () {
      final stored = _stored(valid)..['superseded'] = ['sq-1', 2];

      expect(CollectionServerCopy.decode(jsonEncode(stored)), isNull);
    });

    test('reads a date that will not parse as none', () {
      final stored = _stored(valid);
      (stored['entry'] as Map<String, dynamic>)['updatedAt'] = 'yesterday';

      expect(CollectionServerCopy.decode(jsonEncode(stored)), isNull);
    });
  });

  group('equality', () {
    test('compares the superseded ids as a set', () {
      final snapshot = CollectionEntrySnapshot(
        entry: _entry(),
        copies: [_copy('s1')],
      );
      final one = CollectionServerCopy(
        snapshot: snapshot,
        superseded: const {'sq-1', 'sq-2'},
      );
      final other = CollectionServerCopy(
        snapshot: snapshot,
        superseded: const {'sq-2', 'sq-1'},
      );

      expect(one, other);
      expect(one.hashCode, other.hashCode);
      expect(
        one,
        isNot(
          CollectionServerCopy(snapshot: snapshot, superseded: const {'sq-1'}),
        ),
      );
    });

    test('tells copies apart by their key', () {
      CollectionServerCopy holding(String? key) => CollectionServerCopy(
        snapshot: CollectionEntrySnapshot(
          entry: _entry(),
          copies: [_copy('s1', key: key)],
        ),
      );

      expect(holding('k1'), isNot(holding(null)));
    });
  });

  /// Which copy a row records when the server sends another (#1323). The
  /// walks over the repository call the same functions, so this is what
  /// checks them.
  group('which copy wins', () {
    CollectionEntrySnapshot at(int month, {String id = 'gc-server'}) =>
        CollectionEntrySnapshot(
          entry: _entry().copyWith(
            id: id,
            updatedAt: DateTime.utc(2026, month),
          ),
          copies: [_copy('s$month')],
        );
    CollectionServerCopy recording(int month, {String id = 'gc-server'}) =>
        CollectionServerCopy(
          snapshot: at(month, id: id),
          superseded: const {'sq-old'},
        );
    final incoming = at(5);

    for (final (kind, recorded, stays) in [
      ('a later copy', recording(6), true),
      ('one stamped the same', recording(5), false),
      ('an older one', recording(4), false),
      ('a later copy of another entry', recording(6, id: 'gc-other'), false),
    ]) {
      group('with $kind recorded', () {
        test('it ${stays ? 'stays' : 'gives way'}', () {
          expect(recorded.staysOver(incoming.entry), stays);
          expect(
            CollectionServerCopy.isLater(
              recorded.snapshot.entry,
              incoming.entry,
            ),
            stays,
          );
        });

        test('an answer adds what it moved past, or records its own', () {
          expect(
            CollectionServerCopy.afterAnswer(
              recorded,
              incoming,
              superseded: const {'sq-new'},
            ),
            stays
                ? CollectionServerCopy(
                    snapshot: recorded.snapshot,
                    superseded: const {'sq-old', 'sq-new'},
                  )
                : CollectionServerCopy(
                    snapshot: incoming,
                    superseded: const {'sq-new'},
                  ),
          );
        });

        test('a read leaves it, or takes its place with the list it '
            'had', () {
          expect(
            CollectionServerCopy.afterRead(
              recorded,
              incoming,
              otherwise: const {'sq-new'},
            ),
            stays
                ? isNull
                : CollectionServerCopy(
                    snapshot: incoming,
                    superseded: const {'sq-old'},
                  ),
          );
        });
      });
    }

    test('with none recorded, each records what it brings', () {
      final expected = CollectionServerCopy(
        snapshot: incoming,
        superseded: const {'sq-new'},
      );

      expect(
        CollectionServerCopy.afterAnswer(
          null,
          incoming,
          superseded: const {'sq-new'},
        ),
        expected,
      );
      expect(
        CollectionServerCopy.afterRead(
          null,
          incoming,
          otherwise: const {'sq-new'},
        ),
        expected,
      );
    });
  });
}
