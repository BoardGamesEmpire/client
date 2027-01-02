import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:plugins/src/settings/schema/settings_document.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';

Map<String, Object?> _object(
  Map<String, Object?> properties, [
  Map<String, Object?> more = const {},
]) => {'type': 'object', 'properties': properties, ...more};

const Map<String, Object> _text = {'type': 'string'};
const Map<String, Object> _switch = {'type': 'boolean'};
const Map<String, Object> _list = {
  'type': 'array',
  'items': {'type': 'string'},
};

SettingsFormPlan _plan(
  Map<String, Object?> schema,
  Map<String, Object?> stored,
) => planSettingsForm(
  PluginSettings(schema: schema, config: stored, secrets: const []),
);

Map<String, Object?> _initial(
  Map<String, Object?> schema, [
  Map<String, Object?> stored = const {},
]) => initialSettingValues(_plan(schema, stored), stored);

/// What saves when the form is opened on [stored] and [values] are then
/// changed in it.
Map<String, Object?> _document({
  required Map<String, Object?> schema,
  Map<String, Object?> stored = const {},
  Map<String, Object?> values = const {},
}) {
  final plan = _plan(schema, stored);
  return settingsDocument(
    plan,
    schema: schema,
    stored: stored,
    values: {...initialSettingValues(plan, stored), ...values},
  );
}

void main() {
  group('what the form does not draw', () {
    test('keeps a stored setting the form does not draw', () {
      final doc = _document(
        schema: _object({'a': _text}),
        stored: {'a': 'x', 'old': 1},
        values: {'/a': 'y'},
      );
      expect(doc, {'a': 'y', 'old': 1});
    });

    test('leaves what was stored untouched by the save', () {
      final stored = <String, Object?>{
        'group': <String, Object?>{'a': 'x'},
        'old': <Object?>[
          <String, Object?>{'n': 1},
        ],
      };
      final before = jsonEncode(stored);

      final doc = _document(
        schema: _object({
          'group': _object({'a': _text}),
        }),
        stored: stored,
        values: {'/group/a': 'y'},
      );

      expect(jsonEncode(stored), before);
      expect(doc['old'], stored['old']);
      expect(doc['old'], isNot(same(stored['old'])));
    });

    test('drops a stored setting the schema no longer allows', () {
      final doc = _document(
        schema: _object({'a': _text}, {'additionalProperties': false}),
        stored: {'a': 'x', 'old': 1},
        values: {'/a': 'y'},
      );
      expect(doc, {'a': 'y'});
    });

    test('drops one a group no longer allows', () {
      final doc = _document(
        schema: _object({
          'g': _object({'a': _text}, {'additionalProperties': false}),
        }),
        stored: {
          'g': {'a': 'x', 'old': 1},
          'old': 2,
        },
      );
      expect(doc, {
        'g': {'a': 'x'},
        'old': 2,
      });
    });

    test('drops one no unevaluated setting may be', () {
      final doc = _document(
        schema: _object({'a': _text}, {'unevaluatedProperties': false}),
        stored: {'a': 'x', 'old': 1},
      );
      expect(doc, {'a': 'x'});
    });
  });

  group('what the form shows is what it saves', () {
    test('a default fills an absent setting and is written', () {
      final schema = _object({
        'a': {'type': 'string', 'default': 'd'},
        'n': {'type': 'integer', 'default': 5},
        'c': {
          'enum': ['x', 'y'],
          'default': 'y',
        },
        'l': {
          ..._list,
          'default': ['p', 'q'],
        },
        'j': {
          'type': 'object',
          'default': {'k': 1},
        },
      });

      expect(_initial(schema), {
        '/a': 'd',
        '/n': 5,
        '/c': 'y',
        '/l': 'p\nq',
        '/j': '{\n  "k": 1\n}',
      });
      expect(_document(schema: schema), {
        'a': 'd',
        'n': 5,
        'c': 'y',
        'l': ['p', 'q'],
        'j': {'k': 1},
      });
    });

    test('a switch is written either way', () {
      final schema = _object({'a': _switch, 'b': _switch});

      expect(
        _document(schema: schema, values: {'/b': true}),
        {'a': false, 'b': true},
      );
    });

    test('a required constant is written, and a wrong optional one goes', () {
      final schema = _object(
        {
          'kind': {'const': 'v2'},
          'old': {'const': 'v2'},
          'same': {
            'const': {
              'a': [1],
            },
          },
        },
        {
          'required': ['kind'],
        },
      );

      expect(
        _document(
          schema: schema,
          stored: {
            'old': 'v1',
            'same': {
              'a': [1],
            },
          },
        ),
        {
          'kind': 'v2',
          'same': {
            'a': [1],
          },
        },
      );
    });
  });

  group('a default, once a document is saved', () {
    final schema = _object(
      {
        'a': {'type': 'string', 'default': 'd'},
        'n': {'type': 'integer', 'default': 5},
        'c': {
          'enum': ['x', 'y'],
          'default': 'y',
        },
        'l': {
          ..._list,
          'default': ['p'],
        },
        'j': {
          'type': 'object',
          'default': {'k': 1},
        },
        'needed': {'type': 'string', 'default': 'r'},
        'flag': {'type': 'boolean', 'default': true},
        'b': _text,
      },
      {
        'required': ['needed'],
      },
    );

    test('does not come back for an optional setting that was emptied', () {
      final saved = _document(
        schema: schema,
        values: {'/a': '', '/n': null, '/c': null, '/l': '', '/j': ''},
      );
      expect(saved, {'needed': 'r', 'flag': true});

      expect(_initial(schema, saved), {
        '/a': '',
        '/n': null,
        '/c': null,
        '/l': '',
        '/j': '',
        '/needed': 'r',
        '/flag': true,
        '/b': '',
      });
      expect(_document(schema: schema, stored: saved, values: {'/b': 'x'}), {
        'needed': 'r',
        'flag': true,
        'b': 'x',
      });
    });

    test('still fills what the document must have, and a switch', () {
      expect(
        _document(schema: schema, stored: {'b': 'x'}),
        {'b': 'x', 'needed': 'r', 'flag': true},
      );
    });

    test('does not come back where the saved document is empty', () {
      final schema = _object({
        'a': {'type': 'string', 'default': 'd'},
      });
      final plan = _plan(schema, const {});

      final values = initialSettingValues(plan, const {}, saved: true);
      expect(values, {'/a': ''});
      expect(
        settingsDocument(
          plan,
          schema: schema,
          stored: const {},
          values: values,
          saved: true,
        ),
        <String, Object?>{},
      );
    });

    test('does not bring back an optional group that was emptied', () {
      final group = _object(
        {
          'host': {'type': 'string', 'default': 'h'},
          'port': {'type': 'integer', 'default': 1},
        },
        {
          'required': ['host'],
        },
      );
      final schema = _object({'g': group, 'b': _text});
      final saved = _document(
        schema: schema,
        values: {'/g/host': '', '/g/port': null, '/b': 'x'},
      );
      expect(saved, {'b': 'x'});

      expect(_document(schema: schema, stored: saved), {'b': 'x'});
      // One that is there, or has to be, must have what it requires.
      expect(
        _document(schema: schema, stored: {'g': <String, Object?>{}}),
        {
          'g': {'host': 'h'},
        },
      );
      expect(
        _document(
          schema: {
            ...schema,
            'required': ['g'],
          },
          stored: {'b': 'x'},
        ),
        {
          'b': 'x',
          'g': {'host': 'h'},
        },
      );
    });
  });

  group('emptied settings', () {
    final schema = _object(
      {
        'optional': _text,
        'nullable': {
          'type': ['string', 'null'],
        },
        'required': _text,
        'requiredNullable': {
          'type': ['integer', 'null'],
        },
        'list': _list,
        'requiredList': _list,
        'choice': {
          'enum': ['x'],
        },
        'json': {'type': 'object'},
      },
      {
        'required': ['required', 'requiredNullable', 'requiredList'],
      },
    );

    test('removes an optional one, and writes a required one that allows it '
        'as null', () {
      final doc = _document(
        schema: schema,
        stored: {
          'optional': 'x',
          'nullable': 'x',
          'required': 'x',
          'requiredNullable': 1,
          'list': ['x'],
          'requiredList': ['x'],
          'choice': 'x',
          'json': {'a': 1},
        },
        values: {
          '/optional': '',
          '/nullable': '',
          '/required': '',
          '/requiredNullable': null,
          '/list': ' \n ',
          '/requiredList': '',
          '/choice': null,
          '/json': '  ',
        },
      );

      // A required list with no lines is an empty list, which is a value.
      expect(doc, {'requiredNullable': null, 'requiredList': <Object?>[]});
    });

    test('keeps one that was stored empty and stays so', () {
      final stored = <String, Object?>{
        'optional': '',
        'nullable': null,
        'list': <Object?>[],
      };

      expect(_document(schema: schema, stored: stored), {
        ...stored,
        'requiredNullable': null,
        'requiredList': <Object?>[],
      });
    });
  });

  group('an optional group', () {
    final schema = _object({
      'g': _object({'a': _text, 'b': _text}),
    });

    test('is left out when it ends up empty and was not stored', () {
      expect(_document(schema: schema), <String, Object?>{});
    });

    test('is kept when it was stored, and written once filled', () {
      expect(
        _document(schema: schema, stored: {'g': <String, Object?>{}}),
        {'g': <String, Object?>{}},
      );
      expect(_document(schema: schema, values: {'/g/a': 'x'}), {
        'g': {'a': 'x'},
      });
    });

    test('is written when it is required, even empty', () {
      expect(
        _document(
          schema: {
            ...schema,
            'required': ['g'],
          },
        ),
        {'g': <String, Object?>{}},
      );
    });

    // Nobody can clear a switch or a constant, so one alone must not make an
    // untouched group that the server would refuse.
    test('that nobody touched is left out when it would be refused', () {
      final schema = _object({
        'g': _object(
          {
            'kind': {'const': 'smtp'},
            'tls': _switch,
            'host': _text,
          },
          {
            'required': ['kind', 'host'],
          },
        ),
      });

      expect(_document(schema: schema), <String, Object?>{});
      expect(_document(schema: schema, values: {'/g/tls': true}), {
        'g': {'kind': 'smtp', 'tls': true},
      });
    });

    test('that is complete without being touched is written', () {
      final schema = _object({
        'g': _object({'tls': _switch}),
      });

      expect(_document(schema: schema), {
        'g': {'tls': false},
      });
    });
  });

  group('a stored value of the wrong type', () {
    final schema = _object({
      'text': _text,
      'filled': {'type': 'string', 'default': 'd'},
      'number': {'type': 'number'},
      'integer': {'type': 'integer', 'default': 3},
      'flag': {'type': 'boolean', 'default': true},
      'choice': {
        'enum': ['x', 'y'],
      },
      'list': _list,
    });

    test('starts as the default, else empty', () {
      expect(
        _initial(schema, {
          'text': {'a': 1},
          'filled': false,
          'number': '4',
          'integer': 2.5,
          'flag': 'no',
          'choice': 'z',
          'list': ['a', 1],
        }),
        {
          '/text': '',
          '/filled': 'd',
          '/number': null,
          '/integer': 3,
          '/flag': true,
          '/choice': null,
          '/list': '',
        },
      );
    });

    test('and a number in a text setting starts as its text', () {
      expect(_initial(schema, {'text': 42})['/text'], '42');
    });

    test('and a whole number stored with a point is an integer', () {
      expect(_initial(schema, {'integer': 4.0})['/integer'], same(4));
    });

    test('and a stored null is empty where null is allowed', () {
      final schema = _object({
        'a': {
          'type': ['string', 'null'],
          'default': 'd',
        },
        'b': {'type': 'string', 'default': 'd'},
      });

      expect(_initial(schema, {'a': null, 'b': null}), {'/a': '', '/b': 'd'});
    });
  });

  test('a list is one item to a line, trimmed, without the blank ones', () {
    expect(
      _document(
        schema: _object({'l': _list}),
        values: {'/l': '  a \r\n\n b c \n   \n'},
      ),
      {
        'l': ['a', 'b c'],
      },
    );
  });

  group('a stored value that is no object where a group goes', () {
    final schema = _object({
      'g': _object({'a': _text}),
    });

    for (final stored in <Object?>[null, 'x', 3, <Object?>[]]) {
      test('reads as an empty group, and goes or is replaced: $stored', () {
        expect(_initial(schema, {'g': stored}), {'/g/a': ''});
        expect(
          _document(schema: schema, stored: {'g': stored}),
          <String, Object?>{},
        );
        expect(
          _document(
            schema: schema,
            stored: {'g': stored},
            values: {'/g/a': 'y'},
          ),
          {
            'g': {'a': 'y'},
          },
        );
      });
    }
  });

  group('a JSON setting and the whole document', () {
    test('write what the box holds', () {
      expect(
        _document(
          schema: _object({
            'j': {'type': 'object'},
          }),
          values: {'/j': '{"a": [null, {"~/": 1}]}'},
        ),
        {
          'j': {
            'a': [
              null,
              {'~/': 1},
            ],
          },
        },
      );
      expect(
        _initial({'type': 'array'}, {'a': 1}),
        {'': '{\n  "a": 1\n}'},
      );
      expect(
        _document(schema: {'type': 'array'}, values: {'': '{"b": 2}'}),
        {'b': 2},
      );
      expect(
        _document(
          schema: {'type': 'array'},
          stored: {'a': 1},
          values: {'': ''},
        ),
        <String, Object?>{},
      );
    });

    test('keep what was stored when the box holds no such thing', () {
      const stored = {'j': 1};
      final schema = _object({
        'j': {'type': 'object'},
      });

      for (final text in ['{', '1e999', '[1e999]']) {
        expect(parseSettingJson(text), isNull, reason: text);
        expect(
          _document(schema: schema, stored: stored, values: {'/j': text}),
          stored,
          reason: text,
        );
      }
      for (final text in ['{', '[]', 'null', '3']) {
        expect(
          _document(schema: {}, stored: stored, values: {'': text}),
          stored,
          reason: text,
        );
      }
    });
  });

  test('never throws, whatever is stored or typed', () {
    const awkward = <Object?>[
      null,
      true,
      3,
      2.5,
      double.infinity,
      '',
      '{',
      'a\nb',
      <Object?>[],
      [
        [null],
      ],
      <String, Object?>{},
      {'~/': <Object?>[]},
    ];
    final schema = _object(
      {
        'text': _text,
        'number': {'type': 'integer'},
        'flag': _switch,
        'choice': {
          'enum': ['x'],
        },
        'list': _list,
        'const': {'const': 'x'},
        'json': {'type': 'object'},
        'g': _object({'a/b': _text, '~': _switch}),
        'odd': {'type': 'string', 'default': <Object?>[]},
      },
      {'required': 'no'},
    );

    for (final value in awkward) {
      final stored = <String, Object?>{
        for (final key in (schema['properties']! as Map).keys)
          key as String: value,
      };
      expect(
        () => _initial(schema, stored),
        returnsNormally,
        reason: '$value',
      );
      expect(
        () => _initial({}, stored),
        returnsNormally,
        reason: 'whole $value',
      );
      for (final typed in awkward) {
        expect(
          () => _document(
            schema: schema,
            stored: stored,
            values: {
              for (final path in _initial(schema, stored).keys) path: typed,
              '': typed,
            },
          ),
          returnsNormally,
          reason: '$value $typed',
        );
      }
    }
  });

  group('an optional group nobody touched is left out', () {
    for (final (name, child) in <(String, Map<String, Object?>)>[
      ('a required list', _list),
      (
        'a required setting that allows null',
        {
          'type': ['string', 'null'],
        },
      ),
      ('a required list defaulting to empty', {..._list, 'default': []}),
    ]) {
      test('when it lacks $name', () {
        final doc = _document(
          schema: _object({
            'mail': _object(
              {'x': child, 'tls': _switch},
              {
                'required': ['x'],
              },
            ),
          }),
        );
        expect(doc, <String, Object?>{});
      });
    }
  });

  group('a required group that allows null', () {
    final schema = _object(
      {
        'mail': {
          'type': ['object', 'null'],
          'properties': {'host': _text, 'tls': _switch, 'to': _list},
          'required': ['host'],
        },
      },
      {
        'required': ['mail'],
      },
    );

    for (final (name, stored) in <(String, Map<String, Object?>)>[
      ('stored as null', {'mail': null}),
      ('not stored', {}),
    ]) {
      test('is written as null while untouched, $name', () {
        expect(_document(schema: schema, stored: stored), {'mail': null});
      });

      test('is written as null once emptied again, $name', () {
        final doc = _document(
          schema: schema,
          stored: stored,
          values: {'/mail/host': '', '/mail/to': ''},
        );
        expect(doc, {'mail': null});
      });

      test('is written once filled, $name', () {
        final doc = _document(
          schema: schema,
          stored: stored,
          values: {'/mail/host': 'h'},
        );
        expect(doc, {
          'mail': {'host': 'h', 'tls': false},
        });
      });
    }

    test('stays null while untouched where it is optional', () {
      final doc = _document(
        schema: _object({
          'mail': {
            'type': ['object', 'null'],
            'properties': {'tls': _switch},
          },
        }),
        stored: {'mail': null},
      );
      expect(doc, {'mail': null});
    });
  });

  group('a list nobody touched', () {
    for (final stored in <List<Object?>>[
      [' a', '', 'b'],
      [''],
      ['  '],
    ]) {
      test('is kept as stored: $stored', () {
        final doc = _document(
          schema: _object({'tags': _list}),
          stored: {'tags': stored},
        );
        expect(doc, {'tags': stored});
      });
    }

    test('is trimmed once edited', () {
      final doc = _document(
        schema: _object({'tags': _list}),
        stored: {
          'tags': [' a', 'b'],
        },
        values: {'/tags': ' a\nc '},
      );
      expect(doc, {
        'tags': ['a', 'c'],
      });
    });
  });

  group('unevaluated settings are the unknown ones only without '
      'additional ones', () {
    for (final additional in <Object?>[true, <String, Object?>{}, null]) {
      test('additionalProperties: $additional keeps them', () {
        final doc = _document(
          schema: _object(
            {
              'g': _object({'a': _text}),
            },
            {
              'additionalProperties': additional,
              'unevaluatedProperties': false,
            },
          ),
          stored: {'old': 1},
        );
        expect(doc['old'], 1);
      });
    }

    test('and in a group', () {
      final doc = _document(
        schema: _object({
          'g': _object(
            {'a': _text},
            {'additionalProperties': true, 'unevaluatedProperties': false},
          ),
        }),
        stored: {
          'g': {'old': 1},
        },
      );
      expect(doc, {
        'g': {'old': 1},
      });
    });
  });

  group('on or off that also allows null', () {
    const flag = {
      'type': ['boolean', 'null'],
    };

    test('stays null, or unset, through a save of something else', () {
      final schema = _object({'flag': flag, 'a': _text});

      expect(
        _document(schema: schema, stored: {'flag': null}, values: {'/a': 'x'}),
        {'flag': null, 'a': 'x'},
      );
      expect(_document(schema: schema, values: {'/a': 'x'}), {'a': 'x'});
    });

    test('is put back to null where it is required', () {
      expect(
        _document(
          schema: _object(
            {'flag': flag},
            {
              'required': ['flag'],
            },
          ),
          stored: {'flag': true},
          values: {'/flag': null},
        ),
        {'flag': null},
      );
    });
  });

  group("an object's own default", () {
    Map<String, Object?> schema([Map<String, Object?> more = const {}]) =>
        _object({
          'mail': _object(
            {
              'host': _text,
              'port': {'type': 'integer', 'default': 25},
              'tls': _switch,
            },
            {
              'default': {'host': 'smtp.example', 'tls': true},
              ...more,
            },
          ),
        });

    test('fills a group that is absent, and is written', () {
      expect(_initial(schema()), {
        '/mail/host': 'smtp.example',
        '/mail/port': 25,
        '/mail/tls': true,
      });
      expect(_document(schema: schema()), {
        'mail': {'host': 'smtp.example', 'tls': true, 'port': 25},
      });
    });

    test('fills nothing in a group that is stored', () {
      expect(
        _initial(schema(), {
          'mail': {'port': 1},
        }),
        {'/mail/host': '', '/mail/port': 1, '/mail/tls': false},
      );
    });

    test('does not come back for an optional group that was left out', () {
      expect(_initial(schema(), {'other': 1})['/mail/host'], '');
    });

    test('fills a required group that allows null, rather than null', () {
      final nullable = _object(
        {
          'mail': {
            'type': ['object', 'null'],
            'properties': {'host': _text},
            'default': {'host': 'smtp.example'},
          },
        },
        {
          'required': ['mail'],
        },
      );

      expect(_document(schema: nullable), {
        'mail': {'host': 'smtp.example'},
      });
      expect(_document(schema: nullable, stored: {'mail': null}), {
        'mail': null,
      });
    });

    test('fills the whole document until one is saved', () {
      final root = _object(
        {'a': _text},
        {
          'default': {'a': 'x'},
        },
      );

      expect(_initial(root), {'/a': 'x'});
      expect(_document(schema: root), {'a': 'x'});
      expect(_initial(root, {'b': 1}), {'/a': ''});
      expect(
        initialSettingValues(_plan(root, {}), const {}, saved: true),
        {'/a': ''},
      );
    });

    test('fills the one box too', () {
      final root = {
        'anyOf': <Object?>[],
        'default': {'a': 1},
      };

      expect(jsonDecode(_initial(root)['']! as String), {'a': 1});
    });
  });

  group('a default nobody touched is written as it is', () {
    for (final (name, property) in <(String, Map<String, Object?>)>[
      (
        'a list with blanks round an item',
        {
          ..._list,
          'default': [' guest '],
        },
      ),
      (
        'a list with an empty item',
        {
          ..._list,
          'default': [''],
        },
      ),
      ('the empty text', {..._text, 'default': ''}),
    ]) {
      test(name, () {
        expect(
          _document(
            schema: _object(
              {'a': property},
              {
                'required': ['a'],
              },
            ),
          ),
          {'a': property['default']},
        );
      });
    }
  });

  group('a stored group that may stay out, once emptied', () {
    Map<String, Object?> schema({
      required bool nullable,
      bool required = false,
    }) => _object(
      {
        'mail': {
          'type': nullable ? ['object', 'null'] : 'object',
          'properties': {'host': _text, 'user': _text, 'tls': _switch},
          'required': ['host'],
        },
      },
      {
        'required': [if (required) 'mail'],
      },
    );
    const stored = {
      'mail': {'host': 'h', 'tls': false},
    };

    test('is null where it allows that', () {
      for (final required in [true, false]) {
        expect(
          _document(
            schema: schema(nullable: true, required: required),
            stored: stored,
            values: {'/mail/host': ''},
          ),
          {'mail': null},
          reason: 'required: $required',
        );
      }
    });

    test('goes where it is optional', () {
      expect(
        _document(
          schema: schema(nullable: false),
          stored: stored,
          values: {'/mail/host': ''},
        ),
        <String, Object?>{},
      );
    });

    test('stays while untouched, and while anything is left in it', () {
      expect(
        _document(schema: schema(nullable: true), stored: stored),
        stored,
      );
      expect(
        _document(
          schema: schema(nullable: true),
          stored: stored,
          values: {'/mail/host': '', '/mail/user': 'ada'},
        ),
        {
          'mail': {'user': 'ada', 'tls': false},
        },
      );
      expect(
        _document(
          schema: schema(nullable: true),
          stored: stored,
          values: {'/mail/host': '', '/mail/tls': true},
        ),
        {
          'mail': {'tls': true},
        },
      );
    });

    test('stays when it holds what the form does not draw', () {
      expect(
        _document(
          schema: schema(nullable: true),
          stored: {
            'mail': {'host': 'h', 'old': 1},
          },
          values: {'/mail/host': ''},
        ),
        {
          'mail': {'old': 1, 'tls': false},
        },
      );
    });

    test('stays where it is required and can be nothing else', () {
      expect(
        _document(
          schema: schema(nullable: false, required: true),
          stored: stored,
          values: {'/mail/host': ''},
        ),
        {
          'mail': {'tls': false},
        },
      );
    });
  });
}
