/// How a plugin's settings are drawn, worked out from their JSON Schema
/// (#1241).
///
/// The form draws what it can and leaves the judging to the server. Whatever a
/// schema holds, this answers a plan: what it can't read is a box for JSON.
library;

import 'package:models/domain.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';

sealed class SettingsFormPlan {
  const SettingsFormPlan({this.defaults = const {}});

  /// The schema's own default: what the document holds while there is none.
  final Map<dynamic, dynamic> defaults;
}

/// A field for each setting.
final class SettingsFields extends SettingsFormPlan {
  const SettingsFields(this.fields, {super.defaults});

  final List<SettingField> fields;
}

/// The whole document as one box of JSON.
final class SettingsWholeDocument extends SettingsFormPlan {
  const SettingsWholeDocument({super.defaults});
}

/// Text that may be longer than this gets a field of several lines.
const int _longText = 200;

/// The keywords that make a schema more than a list of fields can show.
const List<String> _beyondFields = [
  r'$ref',
  r'$dynamicRef',
  'allOf',
  'anyOf',
  'oneOf',
  'if',
  'patternProperties',
  'dependentSchemas',
];

const Set<String> _knownTypes = {
  'string',
  'number',
  'integer',
  'boolean',
  'array',
  'object',
};

final RegExp _lineBreak = RegExp(r'[\r\n]');

SettingsFormPlan planSettingsForm(PluginSettings settings) {
  final schema = settings.schema;
  final properties = schema['properties'];
  final defaults = switch (schema['default']) {
    final Map<dynamic, dynamic> defaults => defaults,
    _ => const <dynamic, dynamic>{},
  };
  if (!_isObject(schema) ||
      _isBeyondFields(schema) ||
      _asksForMore(schema) ||
      (properties != null && properties is! Map)) {
    return SettingsWholeDocument(defaults: defaults);
  }
  return SettingsFields(
    _fields(
      schema,
      path: const [],
      stored: settings.config.isEmpty ? defaults : settings.config,
    ),
    defaults: defaults,
  );
}

bool _isObject(Map<String, Object?> schema) => switch (schema['type']) {
  'object' => true,
  final List<dynamic> types =>
    types.contains('object') &&
        types.every((type) => type == 'object' || type == 'null'),
  null => schema['properties'] is Map,
  _ => false,
};

bool _isBeyondFields(Map<dynamic, dynamic> schema) =>
    _beyondFields.any(schema.containsKey) ||
    schema['additionalProperties'] is Map ||
    // Additional settings, allowed or not, leave none unevaluated.
    (schema['unevaluatedProperties'] is Map &&
        !schema.containsKey('additionalProperties')) ||
    _hasSchemaDependency(schema['dependencies']);

/// Whether the older `dependencies` holds more than lists of names.
bool _hasSchemaDependency(Object? dependencies) =>
    dependencies is Map && dependencies.values.any((value) => value is! List);

/// Whether the object [schema] can require a setting it does not declare,
/// which no field could then give.
bool _asksForMore(Map<dynamic, dynamic> schema) {
  final declared = switch (schema['properties']) {
    final Map<dynamic, dynamic> properties => properties.keys.toSet(),
    _ => const <dynamic>{},
  };
  final required = [
    schema['required'],
    for (final keyword in ['dependentRequired', 'dependencies'])
      if (schema[keyword] case final Map<dynamic, dynamic> dependencies)
        ...dependencies.values,
  ];
  final atLeast = schema['minProperties'];
  return (atLeast is num && atLeast > declared.length) ||
      required.whereType<List<dynamic>>().any(
        (names) =>
            names.any((name) => name is String && !declared.contains(name)),
      );
}

/// The fields of the object [schema], in its own order.
List<SettingField> _fields(
  Map<dynamic, dynamic> schema, {
  required List<String> path,
  required Object? stored,
}) {
  final properties = schema['properties'];
  if (properties is! Map) return const [];
  final required = schema['required'];
  return [
    for (final MapEntry(:key, :value) in properties.entries)
      _field(
        '$key',
        value,
        path: [...path, '$key'],
        required: required is List && required.contains(key),
        stored: stored is Map ? stored[key] : null,
      ),
  ];
}

SettingField _field(
  String name,
  Object? property, {
  required List<String> path,
  required bool required,
  required Object? stored,
}) {
  final schema = property is Map ? property : const <String, Object?>{};
  final title = schema['title'];
  final label = title is String && title.trim().isNotEmpty ? title : name;
  final description = switch (schema['description']) {
    final String text => text,
    _ => null,
  };
  final hasDefault = schema.containsKey('default');
  final defaultValue = schema['default'];
  var nullable = false;

  JsonSetting json() => JsonSetting(
    path: path,
    label: label,
    required: required,
    description: description,
    nullable: nullable,
    hasDefault: hasDefault,
    defaultValue: defaultValue,
  );

  SettingField choice(List<({Object? value, String label})> options) {
    final offered = <({Object? value, String label})>[];
    for (final option in options) {
      if (option.value != null &&
          !offered.any((other) => other.value == option.value)) {
        offered.add(option);
      }
    }
    // Null only where the choices and the type both allow it.
    nullable =
        options.any((option) => option.value == null) &&
        (schema['type'] == null || nullable);
    if (offered.isEmpty) return json();
    return ChoiceSetting(
      path: path,
      label: label,
      required: required,
      description: description,
      nullable: nullable,
      hasDefault: hasDefault,
      defaultValue: defaultValue,
      options: offered,
    );
  }

  final String? type;
  switch (schema['type']) {
    case null:
      type = null;
    case final String one when _knownTypes.contains(one):
      type = one;
    case [final String one, 'null'] when _knownTypes.contains(one):
    case ['null', final String one] when _knownTypes.contains(one):
      type = one;
      nullable = true;
    default:
      return json();
  }

  final titled = _titledChoices(schema['oneOf']);
  if (titled != null) {
    final others = _beyondFields.where((keyword) => keyword != 'oneOf');
    return others.any(schema.containsKey) ? json() : choice(titled);
  }
  if (_isBeyondFields(schema)) return json();

  if (schema.containsKey('const')) {
    return ConstantSetting(
      path: path,
      label: label,
      required: required,
      description: description,
      nullable: nullable,
      value: schema['const'],
    );
  }
  if (schema.containsKey('enum')) {
    final values = schema['enum'];
    return values is List && values.every(_isScalar)
        ? choice([for (final value in values) (value: value, label: '$value')])
        : json();
  }

  num? bound(String keyword) => switch (schema[keyword]) {
    final num limit => limit,
    _ => null,
  };

  switch (type) {
    case 'string':
      final maxLength = bound('maxLength');
      return TextSetting(
        path: path,
        label: label,
        required: required,
        description: description,
        nullable: nullable,
        hasDefault: hasDefault,
        defaultValue: defaultValue,
        multiline:
            (maxLength != null && maxLength > _longText) ||
            [stored, defaultValue].any(_hasLineBreak),
        format: switch (schema['format']) {
          final String format => format,
          _ => null,
        },
      );
    case 'number' || 'integer':
      return NumberSetting(
        path: path,
        label: label,
        required: required,
        description: description,
        nullable: nullable,
        hasDefault: hasDefault,
        defaultValue: defaultValue,
        integer: type == 'integer',
        minimum: bound('minimum'),
        maximum: bound('maximum'),
        exclusiveMinimum: bound('exclusiveMinimum'),
        exclusiveMaximum: bound('exclusiveMaximum'),
      );
    // A switch has no third place for null.
    case 'boolean' when nullable:
      return choice(const [
        (value: null, label: ''),
        (value: true, label: 'true'),
        (value: false, label: 'false'),
      ]);
    case 'boolean':
      return SwitchSetting(
        path: path,
        label: label,
        required: required,
        description: description,
        nullable: nullable,
        hasDefault: hasDefault,
        defaultValue: defaultValue,
      );
    case 'array':
      final items = schema['items'];
      // A list box can't show a tuple, nor an item with a break in it.
      final lines =
          items is Map &&
          items['type'] == 'string' &&
          !schema.containsKey('prefixItems') &&
          ![stored, defaultValue].any(
            (list) => list is List && list.any(_hasLineBreak),
          );
      return lines
          ? TextListSetting(
              path: path,
              label: label,
              required: required,
              description: description,
              nullable: nullable,
              hasDefault: hasDefault,
              defaultValue: defaultValue,
            )
          : json();
    default:
      final properties = schema['properties'];
      if (path.length > 1 ||
          properties is! Map ||
          properties.isEmpty ||
          _asksForMore(schema)) {
        return json();
      }
      return GroupSetting(
        path: path,
        label: label,
        required: required,
        description: description,
        nullable: nullable,
        hasDefault: hasDefault,
        defaultValue: defaultValue,
        children: _fields(
          schema,
          path: path,
          stored: stored is Map ? stored : defaultValue,
        ),
      );
  }
}

/// The choices of a `oneOf` whose every branch is a titled constant, or null
/// when [oneOf] is anything else.
List<({Object? value, String label})>? _titledChoices(Object? oneOf) {
  if (oneOf is! List || oneOf.isEmpty) return null;
  final choices = <({Object? value, String label})>[];
  for (final branch in oneOf) {
    if (branch is! Map || !branch.containsKey('const')) return null;
    final value = branch['const'];
    final title = branch['title'];
    if (title is! String || !_isScalar(value)) return null;
    choices.add((value: value, label: title));
  }
  return choices;
}

bool _isScalar(Object? value) =>
    value == null || value is String || value is num || value is bool;

bool _hasLineBreak(Object? value) =>
    value is String && value.contains(_lineBreak);
