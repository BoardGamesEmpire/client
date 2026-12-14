import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';

Game _game({
  String title = 'Old',
  String? subtitle,
  String? description,
  String? image,
  String? thumbnail,
  int? publishYear,
  int? minPlayers,
  int? maxPlayers,
  int? minPlayTime,
  int? maxPlayTime,
  int? minAge,
  double? complexity,
  String? createdById,
}) => Game(
  id: 'g1',
  title: title,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  subtitle: subtitle,
  description: description,
  image: image,
  thumbnail: thumbnail,
  publishYear: publishYear,
  minPlayers: minPlayers,
  maxPlayers: maxPlayers,
  minPlayTime: minPlayTime,
  maxPlayTime: maxPlayTime,
  minAge: minAge,
  complexity: complexity,
  createdById: createdById,
);

CallerAccess _access(AccessExtent update) => CallerAccess.known({
  ResourceType.game: ResourceAccess(
    create: AccessExtent.none,
    read: AccessExtent.all,
    update: update,
    delete: AccessExtent.none,
    manage: AccessExtent.none,
  ),
});

FormControl<String> _control(FormGroup form, String name) =>
    form.control(name) as FormControl<String>;

void _set(FormGroup form, String name, String value) =>
    _control(form, name).value = value;

void main() {
  group('mayEditGame', () {
    final mine = _game(createdById: 'u1');
    final theirs = _game(createdById: 'u2');

    test('all → true for any game', () {
      expect(
        mayEditGame(_access(AccessExtent.all), theirs, userId: 'u1'),
        true,
      );
      expect(
        mayEditGame(_access(AccessExtent.all), _game(), userId: null),
        true,
      );
    });

    test('some with createdById == userId → true', () {
      expect(mayEditGame(_access(AccessExtent.some), mine, userId: 'u1'), true);
    });

    test('some with another creator → false', () {
      expect(
        mayEditGame(_access(AccessExtent.some), theirs, userId: 'u1'),
        false,
      );
    });

    test('some with a null userId → false', () {
      expect(
        mayEditGame(_access(AccessExtent.some), mine, userId: null),
        false,
      );
      // A game with no creator and no user must not match null to null.
      expect(
        mayEditGame(_access(AccessExtent.some), _game(), userId: null),
        false,
      );
    });

    test('none → false', () {
      expect(
        mayEditGame(_access(AccessExtent.none), mine, userId: 'u1'),
        false,
      );
    });

    test('unknown access → false', () {
      expect(
        mayEditGame(const CallerAccess.unknown(), mine, userId: 'u1'),
        false,
      );
    });
  });

  group('buildGameEditForm', () {
    test('seeds every control from the game', () {
      final form = buildGameEditForm(
        _game(
          title: 'T',
          subtitle: 'S',
          description: 'D',
          image: 'https://x.test/i.png',
          thumbnail: 'https://x.test/t.png',
          publishYear: 1999,
          minPlayers: 2,
          maxPlayers: 4,
          minPlayTime: 30,
          maxPlayTime: 60,
          minAge: 10,
          complexity: 2.5,
        ),
      );

      expect(form.value, {
        GameEditControls.title: 'T',
        GameEditControls.subtitle: 'S',
        GameEditControls.description: 'D',
        GameEditControls.image: 'https://x.test/i.png',
        GameEditControls.thumbnail: 'https://x.test/t.png',
        GameEditControls.publishYear: '1999',
        GameEditControls.minPlayers: '2',
        GameEditControls.maxPlayers: '4',
        GameEditControls.minPlayTime: '30',
        GameEditControls.maxPlayTime: '60',
        GameEditControls.minAge: '10',
        GameEditControls.complexity: '2.5',
      });
      expect(form.valid, true);
    });

    test('seeds nulls as empty strings', () {
      final form = buildGameEditForm(_game(title: 'T'));

      expect(form.value, {
        GameEditControls.title: 'T',
        for (final name in [
          GameEditControls.subtitle,
          GameEditControls.description,
          GameEditControls.image,
          GameEditControls.thumbnail,
          GameEditControls.publishYear,
          GameEditControls.minPlayers,
          GameEditControls.maxPlayers,
          GameEditControls.minPlayTime,
          GameEditControls.maxPlayTime,
          GameEditControls.minAge,
          GameEditControls.complexity,
        ])
          name: '',
      });
      expect(form.valid, true);
    });
  });

  group('validators', () {
    test("a blank title → 'required'", () {
      final form = buildGameEditForm(_game());
      _set(form, GameEditControls.title, '   ');

      expect(
        _control(form, GameEditControls.title).hasError(
          ValidationMessage.required,
        ),
        true,
      );
      expect(form.valid, false);
    });

    for (final typed in ['0', '-3', '1.5', 'two', '2147483648']) {
      test("minPlayers '$typed' → 'wholeNumber'", () {
        final form = buildGameEditForm(_game());
        _set(form, GameEditControls.minPlayers, typed);

        expect(
          _control(form, GameEditControls.minPlayers).errors.keys,
          ['wholeNumber'],
        );
      });
    }

    test('2147483647 is a whole number', () {
      final form = buildGameEditForm(_game());
      // Written out, not read from gameIntMax: the server's limit is fixed.
      _set(form, GameEditControls.minAge, '2147483647');

      expect(form.valid, true);
    });

    test("complexity '0' → 'positiveNumber', '2.5' valid", () {
      final form = buildGameEditForm(_game());
      final complexity = _control(form, GameEditControls.complexity)
        ..value = '0';
      expect(complexity.errors.keys, ['positiveNumber']);

      complexity.value = 'NaN';
      expect(complexity.errors.keys, ['positiveNumber']);

      complexity.value = '2.5';
      expect(complexity.valid, true);
      expect(form.valid, true);
    });

    test("minPlayers 4, maxPlayers 2 → 'notBelowMin' on maxPlayers", () {
      final form = buildGameEditForm(_game());
      _set(form, GameEditControls.minPlayers, '4');
      _set(form, GameEditControls.maxPlayers, '2');

      final max = _control(form, GameEditControls.maxPlayers);
      expect(max.errors, {
        'notBelowMin': {'min': 4},
      });
      expect(_control(form, GameEditControls.minPlayers).valid, true);
      expect(form.valid, false);
    });

    test("minPlayTime 60, maxPlayTime 30 → 'notBelowMin' on maxPlayTime", () {
      final form = buildGameEditForm(_game());
      _set(form, GameEditControls.minPlayTime, '60');
      _set(form, GameEditControls.maxPlayTime, '30');

      expect(_control(form, GameEditControls.maxPlayTime).errors, {
        'notBelowMin': {'min': 60},
      });
    });

    test("'notBelowMin' clears when either side is fixed", () {
      final form = buildGameEditForm(_game(minPlayers: 4, maxPlayers: 6));
      final max = _control(form, GameEditControls.maxPlayers);

      _set(form, GameEditControls.maxPlayers, '2');
      expect(max.hasError('notBelowMin'), true);

      // Fixed from the min's side.
      _set(form, GameEditControls.minPlayers, '1');
      expect(max.valid, true);
      expect(form.valid, true);

      _set(form, GameEditControls.minPlayers, '3');
      expect(max.errors, {
        'notBelowMin': {'min': 3},
      });

      // Fixed from the max's side.
      _set(form, GameEditControls.maxPlayers, '3');
      expect(max.valid, true);
      expect(form.valid, true);
    });

    test("'notBelowMin' follows the min's value as it moves", () {
      final form = buildGameEditForm(_game());
      _set(form, GameEditControls.maxPlayers, '2');
      _set(form, GameEditControls.minPlayers, '4');
      final max = _control(form, GameEditControls.maxPlayers);
      expect(max.errors, {
        'notBelowMin': {'min': 4},
      });

      _set(form, GameEditControls.minPlayers, '5');
      expect(max.errors, {
        'notBelowMin': {'min': 5},
      });
    });

    test("'notBelowMin' keeps the max's own errors", () {
      final form = buildGameEditForm(_game());
      final max = _control(form, GameEditControls.maxPlayers);

      _set(form, GameEditControls.maxPlayers, '0');
      expect(max.errors.keys, ['wholeNumber']);

      // A move of the min re-runs the group's check, which must leave the
      // max's own error in place beside its own.
      _set(form, GameEditControls.minPlayers, '4');
      expect(max.errors, {
        'wholeNumber': true,
        'notBelowMin': {'min': 4},
      });

      _set(form, GameEditControls.minPlayers, '3');
      expect(max.errors, {
        'wholeNumber': true,
        'notBelowMin': {'min': 3},
      });

      // Cleared from the min's side: the max's own error stays.
      _set(form, GameEditControls.minPlayers, '');
      expect(max.errors, {'wholeNumber': true});
    });

    test(
      "the range check skips a side that isn't a whole number or is empty",
      () {
        final form = buildGameEditForm(_game());
        final max = _control(form, GameEditControls.maxPlayers);

        _set(form, GameEditControls.minPlayers, 'x');
        _set(form, GameEditControls.maxPlayers, '2');
        expect(max.valid, true);
        expect(_control(form, GameEditControls.minPlayers).errors.keys, [
          'wholeNumber',
        ]);

        _set(form, GameEditControls.minPlayers, '');
        expect(max.valid, true);

        _set(form, GameEditControls.minPlayers, '4');
        _set(form, GameEditControls.maxPlayers, '');
        expect(max.valid, true);
        expect(form.valid, true);
      },
    );

    for (final typed in ['ftp://x', 'example.com/a.png', 'https://', 'x y']) {
      test("image '$typed' → 'webAddress'", () {
        final form = buildGameEditForm(_game());
        _set(form, GameEditControls.image, typed);

        expect(_control(form, GameEditControls.image).errors.keys, [
          'webAddress',
        ]);
      });
    }

    // A pasted address often carries a space at either end (#1290).
    for (final control in [
      GameEditControls.image,
      GameEditControls.thumbnail,
    ]) {
      test('$control with a space round it is valid', () {
        final form = buildGameEditForm(_game());
        _set(form, control, ' https://example.com/new.jpg ');

        expect(_control(form, control).valid, true);
        expect(form.valid, true);
      });
    }

    test('complexity with a decimal comma is valid', () {
      final form = buildGameEditForm(_game());
      final complexity = _control(form, GameEditControls.complexity)
        ..value = '2,5';
      expect(complexity.valid, true);

      for (final typed in ['1,000.5', '1.000,5', '1,2,3', ',']) {
        complexity.value = typed;
        expect(complexity.errors.keys, ['positiveNumber'], reason: typed);
      }
    });

    test("thumbnail 'ftp://x' → 'webAddress'", () {
      final form = buildGameEditForm(_game());
      _set(form, GameEditControls.thumbnail, 'ftp://x');

      expect(_control(form, GameEditControls.thumbnail).errors.keys, [
        'webAddress',
      ]);
    });

    for (final typed in ['https://x.test/a.png', 'http://x.test/a.png']) {
      test("image '$typed' is valid", () {
        final form = buildGameEditForm(_game());
        _set(form, GameEditControls.image, typed);

        expect(form.valid, true);
      });
    }

    test('over-cap stored description untouched is valid and omitted', () {
      final game = _game(description: 'a' * (gameDescriptionMaxLength + 1));
      final form = buildGameEditForm(game);

      expect(form.valid, true);
      expect(gameEditPatchOf(form, game).isEmpty, true);
    });

    test("changed description over cap → 'tooLong'", () {
      final form = buildGameEditForm(_game());
      final description = _control(form, GameEditControls.description)
        ..value = 'a' * (gameDescriptionMaxLength + 1);
      expect(description.errors.keys, ['tooLong']);

      // 20000 UTF-16 units: each emoji is a surrogate pair.
      description.value = '😀' * 10000;
      expect(description.value!.length, gameDescriptionMaxLength);
      expect(description.valid, true);

      description.value = '${'😀' * 10000}a';
      expect(description.errors.keys, ['tooLong']);
    });

    test('a description of only spaces, over the cap, is a clear: valid', () {
      final game = _game(description: 'Stored');
      final form = buildGameEditForm(game);
      _set(
        form,
        GameEditControls.description,
        ' ' * (gameDescriptionMaxLength + 1),
      );

      expect(form.valid, true);
      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(clear: {ClearableGameField.description}),
      );
    });

    test('an over-cap stored description, changed, is checked', () {
      final stored = 'a' * (gameDescriptionMaxLength + 1);
      final form = buildGameEditForm(_game(description: stored));
      final description = _control(form, GameEditControls.description)
        ..value = '${stored}b';
      expect(description.errors.keys, ['tooLong']);

      // Back to what is stored: valid again.
      description.value = stored;
      expect(description.valid, true);
    });
  });

  // Imports store values unfiltered, which PATCH would refuse if sent. A
  // field left as stored isn't sent, so it isn't checked (#1290).
  group('stored values the server would refuse if sent', () {
    test('an untouched year -2200 and age 0 are valid and not sent', () {
      final game = _game(
        publishYear: -2200,
        minAge: 0,
        minPlayers: 0,
        complexity: 0,
        image: 'not a url',
        thumbnail: 'ftp://x',
      );
      final form = buildGameEditForm(game);

      expect(form.valid, true);
      expect(gameEditPatchOf(form, game).isEmpty, true);
    });

    test("the same field changed to '0' → 'wholeNumber'", () {
      final form = buildGameEditForm(_game(publishYear: -2200, minAge: 0));

      _set(form, GameEditControls.publishYear, '0');
      expect(_control(form, GameEditControls.publishYear).errors.keys, [
        'wholeNumber',
      ]);
      // The untouched one is still let through.
      expect(_control(form, GameEditControls.minAge).valid, true);
    });

    test('a stored value typed differently but equal is not checked, nor '
        'sent', () {
      final game = _game(
        minAge: 0,
        complexity: 0,
        image: 'not a url',
        thumbnail: 'ftp://x',
      );
      final form = buildGameEditForm(game);

      _set(form, GameEditControls.minAge, '00');
      _set(form, GameEditControls.complexity, '0.0');
      _set(form, GameEditControls.image, ' not a url ');
      _set(form, GameEditControls.thumbnail, 'ftp://x ');
      _set(form, GameEditControls.title, 'New');

      expect(form.valid, true);
      expect(gameEditPatchOf(form, game), const GameEditPatch(title: 'New'));
    });

    test('a changed stored URL is checked', () {
      final form = buildGameEditForm(_game(image: 'not a url'));

      _set(form, GameEditControls.image, 'still not a url');
      expect(_control(form, GameEditControls.image).errors.keys, [
        'webAddress',
      ]);
    });

    test('a stored value typed back is let through again', () {
      final form = buildGameEditForm(_game(publishYear: -2200));
      final year = _control(form, GameEditControls.publishYear)
        ..value = '-2201';
      expect(year.valid, false);
      year.value = '-2200';
      expect(year.valid, true);
    });

    test('an emptied stored bad value is valid and cleared', () {
      final game = _game(publishYear: -2200);
      final form = buildGameEditForm(game);

      _set(form, GameEditControls.publishYear, '');
      expect(form.valid, true);
      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(clear: {ClearableGameField.publishYear}),
      );
    });

    test("stored minPlayers 4 / maxPlayers 2, untouched → 'notBelowMin'", () {
      final form = buildGameEditForm(_game(minPlayers: 4, maxPlayers: 2));

      expect(_control(form, GameEditControls.maxPlayers).errors, {
        'notBelowMin': {'min': 4},
      });
      expect(form.valid, false);
    });

    // The server compares any stored pair, so the range check compares
    // integers of any sign, untouched or not (#1290).
    test("stored minPlayers 1 / maxPlayers 0, untouched → 'notBelowMin'", () {
      final form = buildGameEditForm(_game(minPlayers: 1, maxPlayers: 0));
      final max = _control(form, GameEditControls.maxPlayers);

      // Only the range error: the max's own check still waits for a change.
      expect(max.errors, {
        'notBelowMin': {'min': 1},
      });
      expect(form.valid, false);
    });

    test("stored minPlayers 2 / maxPlayers -1, untouched → 'notBelowMin'", () {
      final form = buildGameEditForm(_game(minPlayers: 2, maxPlayers: -1));

      expect(_control(form, GameEditControls.maxPlayers).errors, {
        'notBelowMin': {'min': 2},
      });
      expect(form.valid, false);
    });

    test('stored minPlayTime -5 / maxPlayTime -10, untouched → '
        "'notBelowMin'", () {
      final form = buildGameEditForm(_game(minPlayTime: -5, maxPlayTime: -10));

      expect(_control(form, GameEditControls.maxPlayTime).errors, {
        'notBelowMin': {'min': -5},
      });
    });

    test("'abc' typed on one side skips the range check", () {
      final form = buildGameEditForm(_game(minPlayers: 1, maxPlayers: 0));
      final max = _control(form, GameEditControls.maxPlayers);

      _set(form, GameEditControls.maxPlayers, 'abc');
      expect(max.errors, {'wholeNumber': true});

      _set(form, GameEditControls.maxPlayers, '0');
      _set(form, GameEditControls.minPlayers, 'abc');
      expect(_control(form, GameEditControls.minPlayers).errors, {
        'wholeNumber': true,
      });
      // The max is back as stored: no error of its own, and no range check.
      expect(max.valid, true);
    });
  });

  group('gameEditPatchOf', () {
    test('an untouched form is an empty patch', () {
      final game = _game(
        subtitle: 'S',
        description: 'D',
        image: 'https://x.test/i.png',
        thumbnail: 'https://x.test/t.png',
        publishYear: 1999,
        minPlayers: 2,
        maxPlayers: 4,
        minPlayTime: 30,
        maxPlayTime: 60,
        minAge: 10,
        complexity: 2.5,
      );

      final patch = gameEditPatchOf(buildGameEditForm(game), game);
      expect(patch.isEmpty, true);
      expect(patch, const GameEditPatch());
    });

    test('emptied field lands in clear', () {
      final game = _game(subtitle: 'S', publishYear: 1999);
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.subtitle, '');
      _set(form, GameEditControls.publishYear, '');

      final patch = gameEditPatchOf(form, game);
      expect(patch.clear, {
        ClearableGameField.subtitle,
        ClearableGameField.publishYear,
      });
      expect(
        patch,
        const GameEditPatch(
          clear: {ClearableGameField.subtitle, ClearableGameField.publishYear},
        ),
      );
      expect(patch.isEmpty, false);
    });

    test('an all-whitespace string counts as empty', () {
      final game = _game(subtitle: 'S', description: 'D');
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.subtitle, '   ');
      _set(form, GameEditControls.description, '\n\n');

      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(
          clear: {ClearableGameField.subtitle, ClearableGameField.description},
        ),
      );
    });

    test('whitespace typed into an empty field is no change', () {
      final game = _game();
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.subtitle, '  ');

      expect(gameEditPatchOf(form, game).isEmpty, true);
    });

    test('only changed fields are set', () {
      final game = _game(subtitle: 'S', minPlayers: 2);
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.title, 'New');

      expect(gameEditPatchOf(form, game), const GameEditPatch(title: 'New'));
    });

    test('the title is sent trimmed', () {
      final game = _game();
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.title, '  New  ');

      expect(gameEditPatchOf(form, game), const GameEditPatch(title: 'New'));
    });

    test('spaces added round an unchanged title are no change', () {
      final game = _game();
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.title, ' Old ');

      expect(gameEditPatchOf(form, game).isEmpty, true);
    });

    test('a stored title with stray spaces, retyped without them, is sent', () {
      final game = _game(title: 'Catan ');
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.title, 'Catan');

      expect(gameEditPatchOf(form, game), const GameEditPatch(title: 'Catan'));
    });

    test('a stored title with stray spaces, untouched, is no change', () {
      final game = _game(title: ' Catan ');

      expect(gameEditPatchOf(buildGameEditForm(game), game).isEmpty, true);
    });

    test('an address is sent trimmed', () {
      final game = _game(thumbnail: 'https://x.test/t.png');
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.image, 'https://example.com/new.jpg ');

      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(image: 'https://example.com/new.jpg'),
      );
    });

    test('an address typed back with a space round it is no change', () {
      final game = _game(
        image: 'https://x.test/i.png',
        thumbnail: 'https://x.test/t.png',
      );
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.image, ' https://x.test/i.png ');

      expect(gameEditPatchOf(form, game).isEmpty, true);
    });

    test('an address of only spaces is empty', () {
      final game = _game(
        image: 'https://x.test/i.png',
        thumbnail: 'https://x.test/t.png',
      );
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.image, '   ');
      _set(form, GameEditControls.thumbnail, ' ');

      expect(form.valid, true);
      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(
          clear: {ClearableGameField.image, ClearableGameField.thumbnail},
        ),
      );
    });

    test('a complexity with a decimal comma is sent as a number', () {
      final game = _game(complexity: 2.3);
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.complexity, '2,5');

      expect(gameEditPatchOf(form, game), const GameEditPatch(complexity: 2.5));
    });

    test('the other strings go as typed', () {
      final game = _game();
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.subtitle, ' Sub ');
      _set(form, GameEditControls.description, '# Heading\n\nBody  \n');

      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(
          subtitle: ' Sub ',
          description: '# Heading\n\nBody  \n',
        ),
      );
    });

    test('numbers are parsed', () {
      final game = _game();
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.publishYear, '1999');
      _set(form, GameEditControls.minPlayers, ' 2 ');
      _set(form, GameEditControls.maxPlayers, '4');
      _set(form, GameEditControls.minPlayTime, '30');
      _set(form, GameEditControls.maxPlayTime, '60');
      _set(form, GameEditControls.minAge, '10');
      _set(form, GameEditControls.complexity, '2.5');

      expect(form.valid, true);
      expect(
        gameEditPatchOf(form, game),
        const GameEditPatch(
          publishYear: 1999,
          minPlayers: 2,
          maxPlayers: 4,
          minPlayTime: 30,
          maxPlayTime: 60,
          minAge: 10,
          complexity: 2.5,
        ),
      );
    });

    test('a number typed differently but equal is no change', () {
      final game = _game(minPlayers: 2, complexity: 3);
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.minPlayers, '02');
      _set(form, GameEditControls.complexity, '3');

      expect(form.valid, true);
      expect(gameEditPatchOf(form, game).isEmpty, true);
    });

    test('every nullable field can be cleared', () {
      final game = _game(
        subtitle: 'S',
        description: 'D',
        image: 'https://x.test/i.png',
        thumbnail: 'https://x.test/t.png',
        publishYear: 1999,
        minPlayers: 2,
        maxPlayers: 4,
        minPlayTime: 30,
        maxPlayTime: 60,
        minAge: 10,
        complexity: 2.5,
      );
      final form = buildGameEditForm(game);
      for (final name in [
        GameEditControls.subtitle,
        GameEditControls.description,
        GameEditControls.image,
        GameEditControls.thumbnail,
        GameEditControls.publishYear,
        GameEditControls.minPlayers,
        GameEditControls.maxPlayers,
        GameEditControls.minPlayTime,
        GameEditControls.maxPlayTime,
        GameEditControls.minAge,
        GameEditControls.complexity,
      ]) {
        _set(form, name, '');
      }

      expect(
        gameEditPatchOf(form, game),
        GameEditPatch(clear: ClearableGameField.values.toSet()),
      );
    });

    test('an invalid form throws', () {
      final game = _game();
      final form = buildGameEditForm(game);
      _set(form, GameEditControls.title, '');

      expect(() => gameEditPatchOf(form, game), throwsArgumentError);
    });

    group('thumbnail follows image', () {
      test('image set, thumbnail empty → thumbnail takes the image', () {
        final game = _game();
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.image, 'https://x.test/i.png');

        expect(
          gameEditPatchOf(form, game),
          const GameEditPatch(
            image: 'https://x.test/i.png',
            thumbnail: 'https://x.test/i.png',
          ),
        );
      });

      test('a typed thumbnail is kept', () {
        final game = _game();
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.image, 'https://x.test/i.png');
        _set(form, GameEditControls.thumbnail, 'https://x.test/t.png');

        expect(
          gameEditPatchOf(form, game),
          const GameEditPatch(
            image: 'https://x.test/i.png',
            thumbnail: 'https://x.test/t.png',
          ),
        );
      });

      test('both emptied → both cleared', () {
        final game = _game(
          image: 'https://x.test/i.png',
          thumbnail: 'https://x.test/t.png',
        );
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.image, '');
        _set(form, GameEditControls.thumbnail, '');

        expect(
          gameEditPatchOf(form, game),
          const GameEditPatch(
            clear: {ClearableGameField.image, ClearableGameField.thumbnail},
          ),
        );
      });

      test('image unchanged and thumbnail emptied → thumbnail set, not '
          'cleared', () {
        final game = _game(
          image: 'https://x.test/i.png',
          thumbnail: 'https://x.test/t.png',
        );
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.thumbnail, '');

        expect(
          gameEditPatchOf(form, game),
          const GameEditPatch(thumbnail: 'https://x.test/i.png'),
        );
      });

      test(
        'a stored image with no thumbnail fills it on an untouched save',
        () {
          final game = _game(image: 'https://x.test/i.png');
          final form = buildGameEditForm(game);

          expect(
            gameEditPatchOf(form, game),
            const GameEditPatch(thumbnail: 'https://x.test/i.png'),
          );
        },
      );

      test('no image and no thumbnail, untouched, is no change', () {
        final game = _game();

        expect(gameEditPatchOf(buildGameEditForm(game), game).isEmpty, true);
      });

      test('a stored image and thumbnail, untouched, is no change', () {
        final game = _game(
          image: 'https://x.test/i.png',
          thumbnail: 'https://x.test/t.png',
        );

        expect(gameEditPatchOf(buildGameEditForm(game), game).isEmpty, true);
      });

      test('an image pasted with a space round it is copied trimmed', () {
        final game = _game();
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.image, ' https://example.com/new.jpg ');

        expect(
          gameEditPatchOf(form, game),
          const GameEditPatch(
            image: 'https://example.com/new.jpg',
            thumbnail: 'https://example.com/new.jpg',
          ),
        );
      });

      test('a stored image with no thumbnail fills it on any other change', () {
        final game = _game(image: 'https://x.test/i.png');
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.title, 'New');

        expect(
          gameEditPatchOf(form, game),
          const GameEditPatch(
            title: 'New',
            thumbnail: 'https://x.test/i.png',
          ),
        );
      });

      test("a stored image that isn't a URL isn't copied", () {
        final game = _game(image: 'not a url');
        final form = buildGameEditForm(game);
        _set(form, GameEditControls.title, 'New');

        expect(form.valid, true);
        expect(gameEditPatchOf(form, game), const GameEditPatch(title: 'New'));
      });
    });
  });

  group('gameEditPatchLanded', () {
    final opening = _game(
      title: 'Catan',
      description: 'Trade.',
      minAge: 10,
      subtitle: 'Base',
    );

    bool landed(GameEditPatch patch, Game live) =>
        gameEditPatchLanded(patch, live: live, opening: opening);

    test('every field set as sent, and every one cleared empty, landed', () {
      const patch = GameEditPatch(
        title: 'Catan: Revised',
        minAge: 12,
        clear: {ClearableGameField.subtitle},
      );
      final live = _game(
        title: 'Catan: Revised',
        description: 'Trade.',
        minAge: 12,
      );

      expect(landed(patch, live), true);
    });

    test('a game still as it opened did not land', () {
      expect(
        landed(const GameEditPatch(title: 'Catan: Revised'), opening),
        false,
      );
      expect(
        landed(
          const GameEditPatch(clear: {ClearableGameField.subtitle}),
          opening,
        ),
        false,
      );
    });

    test('one field not as sent did not land', () {
      const patch = GameEditPatch(title: 'Catan: Revised', minAge: 12);
      final live = _game(
        title: 'Catan: Revised',
        description: 'Trade.',
        minAge: 10,
        subtitle: 'Base',
      );

      expect(landed(patch, live), false);
    });

    test('a description stored other than sent, as the server sanitizes '
        'it, landed once it is no longer the one the form opened with', () {
      const patch = GameEditPatch(description: '<b>Trade</b> more.');
      final sanitized = _game(
        title: 'Catan',
        description: 'Trade more.',
        minAge: 10,
        subtitle: 'Base',
      );

      expect(landed(patch, sanitized), true);
      expect(landed(patch, opening), false);
    });
  });

  group('GameEditPatch', () {
    test('isEmpty only with nothing set or cleared', () {
      expect(const GameEditPatch().isEmpty, true);
      expect(const GameEditPatch(complexity: 1).isEmpty, false);
      expect(
        const GameEditPatch(clear: {ClearableGameField.minAge}).isEmpty,
        false,
      );
    });
  });
}
