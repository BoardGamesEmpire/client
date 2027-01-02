import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';

SettingsFormPlan _plan(
  Map<String, Object?> schema, {
  Map<String, Object?> config = const {},
}) => planSettingsForm(
  PluginSettings(schema: schema, config: config, secrets: const []),
);

Map<String, Object?> _object(
  Map<String, Object?> properties, [
  Map<String, Object?> more = const {},
]) => {'type': 'object', 'properties': properties, ...more};

/// The one field the plan draws for a single property.
SettingField _field(Object? property, {Object? stored}) {
  final plan = _plan(
    _object({'a': property}),
    config: {'a': ?stored},
  );
  return (plan as SettingsFields).fields.single;
}

/// Values a plugin's author, or nobody, might put where a keyword goes.
const List<Object?> _awkward = [
  null,
  true,
  false,
  0,
  -1.5,
  '',
  'object',
  <Object?>[],
  [null],
  [
    [
      [1],
    ],
  ],
  <String, Object?>{},
  {'type': 5},
  {'~/': null},
];

void main() {
  group('the whole document is one box', () {
    for (final (name, schema) in <(String, Map<String, Object?>)>[
      ('a root that is not an object', {'type': 'array'}),
      ('an empty schema', {}),
      (r'a root with $ref', _object({}, {r'$ref': '#/x'})),
      (r'a root with $dynamicRef', _object({}, {r'$dynamicRef': '#x'})),
      ('a root with allOf', _object({}, {'allOf': <Object?>[]})),
      ('a root with anyOf', _object({}, {'anyOf': <Object?>[]})),
      ('a root with oneOf', _object({}, {'oneOf': <Object?>[]})),
      ('a root with if', _object({}, {'if': <String, Object?>{}})),
      (
        'a root with patternProperties',
        _object({}, {'patternProperties': <String, Object?>{}}),
      ),
      (
        'a root whose other settings have a schema',
        _object({}, {
          'additionalProperties': {'type': 'string'},
        }),
      ),
      (
        'a root whose unevaluated settings have a schema',
        _object({}, {
          'unevaluatedProperties': {'type': 'string'},
        }),
      ),
      ('properties that are no map', {'type': 'object', 'properties': 3}),
      (
        'a root with dependentSchemas',
        _object({}, {'dependentSchemas': <String, Object?>{}}),
      ),
      (
        'a root with a dependency that is a schema',
        _object({}, {
          'dependencies': {
            'a': {
              'required': ['b'],
            },
          },
        }),
      ),
      (
        'a root that requires a setting it does not declare',
        _object({}, {
          'required': ['b'],
        }),
      ),
      (
        'a root where one setting requires another it does not declare',
        _object(
          {
            'a': {'type': 'string'},
          },
          {
            'dependentRequired': {
              'a': ['b'],
            },
          },
        ),
      ),
      (
        'a root that must have more settings than it declares',
        {'type': 'object', 'minProperties': 1},
      ),
    ]) {
      test('for $name', () {
        expect(_plan(schema), isA<SettingsWholeDocument>());
      });
    }

    test('but not for a root rule that only constrains', () {
      final plan = _plan(
        _object(
          {
            'a': {'type': 'string'},
          },
          {
            'dependentRequired': <String, Object?>{},
            'minProperties': 1,
            'not': <String, Object?>{},
            'additionalProperties': false,
          },
        ),
      );

      expect((plan as SettingsFields).fields.single, isA<TextSetting>());
    });

    test('nor for a dependency between settings that are drawn', () {
      for (final keyword in ['dependentRequired', 'dependencies']) {
        final plan = _plan(
          _object(
            {
              'a': {'type': 'string'},
              'b': {'type': 'string'},
            },
            {
              keyword: {
                'a': ['b'],
              },
            },
          ),
        );

        expect((plan as SettingsFields).fields, hasLength(2), reason: keyword);
      }
    });

    test('nor for unevaluated settings that additional ones leave none of', () {
      for (final additional in [true, false]) {
        final plan = _plan(
          _object(
            {
              'a': {'type': 'string'},
            },
            {
              'additionalProperties': additional,
              'unevaluatedProperties': {'type': 'string'},
            },
          ),
        );

        expect(plan, isA<SettingsFields>(), reason: '$additional');
      }
    });

    test('nor for an open root with nothing in it, as with secrets only', () {
      final plan = _plan({'type': 'object'});

      expect((plan as SettingsFields).fields, isEmpty);
    });

    test('and a root of no type with properties is an object', () {
      final plan = _plan({
        'properties': {
          'a': {'type': 'string'},
        },
      });

      expect(plan, isA<SettingsFields>());
    });
  });

  group('a setting the form cannot draw is a JSON box', () {
    for (final keyword in [
      r'$ref',
      r'$dynamicRef',
      'allOf',
      'anyOf',
      'oneOf',
      'if',
      'patternProperties',
    ]) {
      test('with $keyword', () {
        expect(
          _field({'type': 'string', keyword: <Object?>[]}),
          isA<JsonSetting>(),
        );
      });
    }

    for (final keyword in ['additionalProperties', 'unevaluatedProperties']) {
      test('with other settings of its own that have a schema: $keyword', () {
        expect(
          _field({
            'type': 'object',
            'properties': {
              'b': {'type': 'string'},
            },
            keyword: {'type': 'string'},
          }),
          isA<JsonSetting>(),
        );
      });
    }

    test('with more in it than it declares', () {
      for (final more in <Map<String, Object?>>[
        {'dependentSchemas': <String, Object?>{}},
        {
          'required': ['c'],
        },
        {'minProperties': 2},
      ]) {
        expect(
          _field(
            _object({
              'b': {'type': 'string'},
            }, more),
          ),
          isA<JsonSetting>(),
          reason: '$more',
        );
      }
    });

    test('with a type it does not know', () {
      expect(_field({'type': 'date'}), isA<JsonSetting>());
      expect(_field({'type': 7}), isA<JsonSetting>());
      expect(_field(<String, Object?>{}), isA<JsonSetting>());
      expect(_field(false), isA<JsonSetting>());
    });

    test('but a oneOf of titled constants is a choice with those titles', () {
      final field = _field({
        'oneOf': [
          {'const': 'a', 'title': 'Apples'},
          {'const': 2, 'title': 'Two'},
        ],
      });

      expect((field as ChoiceSetting).options, [
        (value: 'a', label: 'Apples'),
        (value: 2, label: 'Two'),
      ]);
    });

    test('and a oneOf with an untitled branch is not', () {
      expect(
        _field({
          'oneOf': [
            {'const': 'a', 'title': 'Apples'},
            {'const': 'b'},
          ],
        }),
        isA<JsonSetting>(),
      );
    });
  });

  test('a type that also allows null is drawn as the type', () {
    final field = _field({
      'type': ['null', 'integer'],
    });

    expect(field, isA<NumberSetting>());
    expect(field.nullable, isTrue);
  });

  // A switch has no third place for null.
  test('on or off that also allows null is a choice', () {
    final field = _field({
      'type': ['boolean', 'null'],
      'default': true,
    });

    expect((field as ChoiceSetting).options, [
      (value: true, label: 'true'),
      (value: false, label: 'false'),
    ]);
    expect(field.nullable, isTrue);
    expect(field.defaultValue, isTrue);
  });

  test('any other list of types is a JSON box', () {
    for (final types in [
      ['string', 'integer'],
      ['string'],
      ['null', 'null'],
      ['string', 'null', 'integer'],
      <String>[],
    ]) {
      expect(_field({'type': types}), isA<JsonSetting>(), reason: '$types');
    }
  });

  group('constants, choices and lists', () {
    test('a const is not drawn, and keeps its value', () {
      final field = _field({'const': 'v2'});

      expect((field as ConstantSetting).value, 'v2');
    });

    test('an enum of scalars is a choice labelled by each value', () {
      final field = _field({
        'type': 'string',
        'enum': ['a', 'b', 'a'],
      });

      expect((field as ChoiceSetting).options, [
        (value: 'a', label: 'a'),
        (value: 'b', label: 'b'),
      ]);
      expect(field.nullable, isFalse);
    });

    for (final (name, property) in <(String, Map<String, Object?>)>[
      (
        'a type that allows null around an enum that does not',
        {
          'type': ['string', 'null'],
          'enum': ['a', 'b'],
        },
      ),
      (
        'an enum with null under a type that does not allow it',
        {
          'type': 'string',
          'enum': ['a', null],
        },
      ),
      (
        'a titled null under a type that does not allow it',
        {
          'type': 'string',
          'oneOf': [
            {'const': 'a', 'title': 'A'},
            {'const': null, 'title': 'None'},
          ],
        },
      ),
      (
        'titled choices without null under a type that allows it',
        {
          'type': ['null', 'string'],
          'oneOf': [
            {'const': 'a', 'title': 'A'},
          ],
        },
      ),
    ]) {
      test('a choice is not nullable with $name', () {
        final field = _field(property);

        expect(field, isA<ChoiceSetting>());
        expect(field.nullable, isFalse);
      });
    }

    for (final (name, property) in <(String, Map<String, Object?>)>[
      (
        'a type that allows it',
        {
          'type': ['string', 'null'],
          'enum': ['a', null],
        },
      ),
      (
        'no type, as titled choices',
        {
          'oneOf': [
            {'const': 'a', 'title': 'A'},
            {'const': null, 'title': 'None'},
          ],
        },
      ),
    ]) {
      test('a choice is nullable with null among it and $name', () {
        expect(_field(property).nullable, isTrue);
      });
    }

    test('a null among the choices means the setting may be null', () {
      final field = _field({
        'enum': [1, true, null],
      });

      expect((field as ChoiceSetting).options, [
        (value: 1, label: '1'),
        (value: true, label: 'true'),
      ]);
      expect(field.nullable, isTrue);
    });

    test('an enum of anything else is a JSON box', () {
      for (final values in [
        <Object?>[],
        [null],
        [
          <String, Object?>{},
        ],
        [
          [1],
        ],
        'a',
      ]) {
        expect(_field({'enum': values}), isA<JsonSetting>(), reason: '$values');
      }
    });

    test('an array is a list of lines only when its items are text', () {
      expect(
        _field({
          'type': 'array',
          'items': {'type': 'string'},
        }),
        isA<TextListSetting>(),
      );
      for (final items in [
        null,
        true,
        {'type': 'integer'},
        [
          {'type': 'string'},
        ],
      ]) {
        expect(
          _field({'type': 'array', 'items': items}),
          isA<JsonSetting>(),
          reason: '$items',
        );
      }
      expect(
        _field({
          'type': 'array',
          'prefixItems': [
            {'type': 'integer'},
          ],
          'items': {'type': 'string'},
        }),
        isA<JsonSetting>(),
      );
    });
  });

  test('an object is a group at the first level and a JSON box below it', () {
    final field = _field({
      'type': 'object',
      'required': ['b'],
      'properties': {
        'b': {'type': 'boolean'},
        'c': {
          'type': 'object',
          'properties': {
            'd': {'type': 'string'},
          },
        },
      },
    });

    final [b, c] = (field as GroupSetting).children;
    expect(b, isA<SwitchSetting>());
    expect(b.path, ['a', 'b']);
    expect(b.required, isTrue);
    expect(c, isA<JsonSetting>());
    expect(c.path, ['a', 'c']);
    expect(c.required, isFalse);
    expect(_field({'type': 'object'}), isA<JsonSetting>());
    expect(
      _field({'type': 'object', 'properties': <String, Object?>{}}),
      isA<JsonSetting>(),
    );
  });

  test("a label is the title, else the name, in the schema's order", () {
    final plan = _plan(
      _object(
        {
          'zeta': {'type': 'string', 'title': 'Zed', 'description': 'Last'},
          'alpha': {'type': 'string', 'title': '  '},
          'a/b': {'type': 'string', 'title': 3, 'description': 4},
        },
        {
          'required': ['alpha', 7],
        },
      ),
    );

    final fields = (plan as SettingsFields).fields;
    expect(fields.map((f) => f.label), ['Zed', 'alpha', 'a/b']);
    expect(fields.map((f) => f.description), ['Last', null, null]);
    expect(fields.map((f) => f.required), [false, true, false]);
  });

  group('text and lists with line breaks', () {
    test('text is one line unless it may be long or already has breaks', () {
      bool multiline(Map<String, Object?> property, {Object? stored}) =>
          (_field(property, stored: stored) as TextSetting).multiline;

      expect(multiline({'type': 'string'}), isFalse);
      expect(multiline({'type': 'string', 'maxLength': 200}), isFalse);
      expect(multiline({'type': 'string', 'maxLength': 201}), isTrue);
      expect(multiline({'type': 'string'}, stored: 'a\nb'), isTrue);
      expect(multiline({'type': 'string'}, stored: 'a\rb'), isTrue);
      expect(multiline({'type': 'string', 'default': 'a\nb'}), isTrue);
    });

    test('a list with a line break in an item is a JSON box', () {
      const property = {
        'type': 'array',
        'items': {'type': 'string'},
      };

      expect(_field(property, stored: ['a\nb']), isA<JsonSetting>());
      expect(
        _field({
          ...property,
          'default': ['a\nb'],
        }),
        isA<JsonSetting>(),
      );
    });
  });

  test('keeps what a number may be', () {
    final field = _field({
      'type': 'number',
      'minimum': 1,
      'maximum': 9.5,
      'exclusiveMinimum': 0,
      'exclusiveMaximum': 10,
    });

    field as NumberSetting;
    expect(field.integer, isFalse);
    expect(field.minimum, 1);
    expect(field.maximum, 9.5);
    expect(field.exclusiveMinimum, 0);
    expect(field.exclusiveMaximum, 10);
  });

  test('never throws, whatever a keyword holds', () {
    for (final keyword in [
      'type',
      'properties',
      'required',
      'additionalProperties',
      'unevaluatedProperties',
      'title',
      'description',
      'enum',
      'const',
      'oneOf',
      'items',
      'maxLength',
      'minimum',
      'format',
      'default',
    ]) {
      for (final value in _awkward) {
        final property = {'type': 'string', keyword: value};
        for (final schema in [
          _object({'a': property}),
          _object({'a': value, '~/': property}),
          _object({
            'a': _object({'b': property}, {keyword: value}),
          }),
          {..._object({}), keyword: value},
          {keyword: value},
        ]) {
          for (final config in <Map<String, Object?>>[
            {},
            {'a': value},
            {
              'a': {'b': value},
            },
          ]) {
            expect(
              () => _plan(schema, config: config),
              returnsNormally,
              reason: '$schema $config',
            );
          }
        }
      }
    }
  });
}
