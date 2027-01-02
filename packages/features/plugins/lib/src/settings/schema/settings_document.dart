/// What a settings form starts with, and the document it saves (#1241).
///
/// A value is keyed by its setting's JSON pointer, and is what its field
/// holds: text for text, a list and JSON, a number or null, a bool, or the
/// chosen value or null.
library;

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';

/// The largest integer every platform holds exactly.
const int _maxSafeInteger = 9007199254740991;

const DeepCollectionEquality _deepEquals = DeepCollectionEquality();

/// What each field of [plan] starts with, given the [stored] document.
///
/// Nothing stored reads as an empty document, and every default fills its
/// setting then. In a document somebody saved, an optional setting that is
/// absent was left empty, and its default would undo that. So there only a
/// setting the document must have takes its default, and a switch, which a
/// save never leaves out. Pass [saved] for an empty document known to have
/// been saved, which looks like none.
Map<String, Object?> initialSettingValues(
  SettingsFormPlan plan,
  Map<String, Object?> stored, {
  bool saved = false,
}) => switch (plan) {
  SettingsWholeDocument() => {'': _jsonText(stored)},
  SettingsFields(:final fields) => _initialValues(
    fields,
    stored,
    saved: saved || stored.isNotEmpty,
  ),
};

Map<String, Object?> _initialValues(
  List<SettingField> fields,
  Map<dynamic, dynamic> stored, {
  required bool saved,
  bool inLeftOutGroup = false,
}) {
  final values = <String, Object?>{};
  for (final field in fields) {
    final name = field.path.last;
    switch (field) {
      case ConstantSetting():
        break;
      case GroupSetting(:final children):
        final group = stored[name];
        values.addAll(
          _initialValues(
            children,
            group is Map ? group : const {},
            saved: saved,
            inLeftOutGroup:
                group is! Map && (!field.required || field.nullable),
          ),
        );
      default:
        values[field.pointer] = _start(
          field,
          present: stored.containsKey(name),
          stored: stored[name],
          takesDefault:
              !saved ||
              stored.containsKey(name) ||
              field is SwitchSetting ||
              (field.required && !inLeftOutGroup),
        );
    }
  }
  return values;
}

/// What [field] starts with: what is stored when it is of the right type, else
/// the default where it [takesDefault], else nothing.
Object? _start(
  SettingField field, {
  required bool present,
  required Object? stored,
  required bool takesDefault,
}) {
  if (present) {
    if (stored == null && field.nullable) return _empty(field);
    final value = _shown(field, stored);
    if (value != null) return value;
  }
  final fallback = takesDefault && field.hasDefault
      ? _shown(field, field.defaultValue)
      : null;
  return fallback ?? _empty(field);
}

Object? _empty(SettingField field) => switch (field) {
  TextSetting() || TextListSetting() || JsonSetting() => '',
  SwitchSetting() => false,
  _ => null,
};

/// [value] as [field] holds it, or null when it is of the wrong type.
Object? _shown(SettingField field, Object? value) => switch (field) {
  TextSetting() => switch (value) {
    final String text => text,
    final num number => '$number',
    _ => null,
  },
  NumberSetting(:final integer) => _number(value, integer: integer),
  SwitchSetting() => value is bool ? value : null,
  ChoiceSetting(:final options) =>
    options.where((option) => option.value == value).firstOrNull?.value,
  TextListSetting() =>
    value is List && value.every((item) => item is String)
        ? value.join('\n')
        : null,
  JsonSetting() => _jsonText(value),
  GroupSetting() || ConstantSetting() => null,
};

num? _number(Object? value, {required bool integer}) {
  if (value is! num || !value.isFinite) return null;
  if (!integer || value is int) return value;
  if (value != value.roundToDouble()) return null;
  return value.abs() <= _maxSafeInteger ? value.toInt() : value;
}

String _jsonText(Object? value) =>
    JsonEncoder.withIndent('  ', (_) => null).convert(value);

/// The JSON that [text] holds, or null when it holds none. A number too large
/// to send back is none.
({Object? value})? parseSettingJson(String text) {
  final Object? value;
  try {
    value = jsonDecode(text);
  } on FormatException {
    return null;
  }
  return _isSendable(value) ? (value: value) : null;
}

/// Whether [value] can be encoded again: a number past what a double holds
/// decodes as infinity, which can't.
bool _isSendable(Object? value) => switch (value) {
  final num number => number.isFinite,
  final Map<dynamic, dynamic> map => map.values.every(_isSendable),
  final List<dynamic> list => list.every(_isSendable),
  _ => true,
};

/// The document a save sends: [stored], with what the form shows put in.
/// [saved] is as for [initialSettingValues].
///
/// A value that is not what its field holds leaves the stored setting as it
/// is. The form refuses to save one.
Map<String, Object?> settingsDocument(
  SettingsFormPlan plan, {
  required Map<String, Object?> schema,
  required Map<String, Object?> stored,
  required Map<String, Object?> values,
  bool saved = false,
}) {
  switch (plan) {
    case SettingsWholeDocument():
      final text = values[''];
      if (text is String) {
        if (text.trim().isEmpty) return {};
        final parsed = parseSettingJson(text)?.value;
        if (parsed is Map) return _copyMap(parsed);
      }
      return _copyMap(stored);
    case SettingsFields(:final fields):
      final document = _copyMap(stored);
      _dropForbidden(document, schema);
      _write(
        document,
        fields,
        schema: schema,
        values: values,
        initial: initialSettingValues(plan, stored, saved: saved),
      );
      return document;
  }
}

Map<String, Object?> _copyMap(Map<dynamic, dynamic> map) => {
  for (final MapEntry(:key, :value) in map.entries) '$key': _copy(value),
};

Object? _copy(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => _copyMap(map),
  final List<dynamic> list => [for (final item in list) _copy(item)],
  _ => value,
};

/// Drops from [target] what [schema] refuses to hold, which nobody could
/// remove in the form.
void _dropForbidden(Map<String, Object?> target, Object? schema) {
  if (schema is! Map) return;
  // Unevaluated settings are the unknown ones, unless additional settings are
  // allowed or a dependency can name more.
  final closed =
      schema['additionalProperties'] == false ||
      (schema['unevaluatedProperties'] == false &&
          !schema.containsKey('additionalProperties') &&
          !schema.containsKey('dependentSchemas') &&
          !schema.containsKey('dependencies'));
  if (!closed) return;
  final properties = schema['properties'];
  target.removeWhere(
    (name, _) => properties is! Map || !properties.containsKey(name),
  );
}

void _write(
  Map<String, Object?> target,
  List<SettingField> fields, {
  required Object? schema,
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) {
  for (final field in fields) {
    final name = field.path.last;
    final pointer = field.pointer;
    switch (field) {
      case GroupSetting(:final children):
        final stored = target[name];
        final group = stored is Map ? _copyMap(stored) : <String, Object?>{};
        final properties = schema is Map ? schema['properties'] : null;
        final groupSchema = properties is Map ? properties[name] : null;
        _dropForbidden(group, groupSchema);
        _write(
          group,
          children,
          schema: groupSchema,
          values: values,
          initial: initial,
        );
        // Null stands for the whole group until something in it is filled.
        if (field.nullable &&
            stored is! Map &&
            (field.required || target.containsKey(name)) &&
            _isUnfilled(children, values: values, initial: initial)) {
          target[name] = null;
        } else if (!_leavesOut(
          field,
          group,
          wasStored: stored is Map,
          values: values,
          initial: initial,
        )) {
          target[name] = group;
        } else if (!(field.nullable && stored == null)) {
          target.remove(name);
        }
      case ConstantSetting(:final value):
        if (field.required) {
          target[name] = _copy(value);
        } else if (!_deepEquals.equals(target[name], value)) {
          // Any other value breaks the schema, and nobody can change it.
          target.remove(name);
        }
      default:
        if (values.containsKey(pointer)) {
          _writeValue(
            target,
            field,
            values[pointer],
            initial: initial[pointer],
          );
        }
    }
  }
}

void _writeValue(
  Map<String, Object?> target,
  SettingField field,
  Object? value, {
  required Object? initial,
}) {
  final name = field.path.last;
  // A list nobody touched stays as stored: reading its text back would tidy
  // it.
  final stored = target[name];
  if (field is TextListSetting &&
      value == initial &&
      stored is List &&
      stored.every((item) => item is String)) {
    return;
  }
  // A switch is never empty: it is on or off.
  if (field is! SwitchSetting &&
      (value == null || (value is String && _isBlank(field, value)))) {
    _writeEmpty(target, field);
    return;
  }
  switch (field) {
    case TextSetting() when value is String:
      target[name] = value;
    case NumberSetting(:final integer):
      final number = _number(value, integer: integer);
      if (number != null) target[name] = number;
    case SwitchSetting() when value is bool:
      target[name] = value;
    case ChoiceSetting():
      target[name] = value;
    case TextListSetting() when value is String:
      target[name] = [
        for (final line in const LineSplitter().convert(value))
          if (line.trim().isNotEmpty) line.trim(),
      ];
    case JsonSetting() when value is String:
      final parsed = parseSettingJson(value);
      if (parsed != null) target[name] = parsed.value;
    default:
      break;
  }
}

/// Whether the text [value] leaves [field] without a value. A choice may be
/// the empty text.
bool _isBlank(SettingField field, String value) => switch (field) {
  TextSetting() => value.isEmpty,
  ChoiceSetting() => false,
  _ => value.trim().isEmpty,
};

void _writeEmpty(Map<String, Object?> target, SettingField field) {
  final name = field.path.last;
  // One stored empty was not emptied, and stays as it is.
  final storedEmpty =
      target.containsKey(name) &&
      switch (target[name]) {
        null => field.nullable,
        '' => field is TextSetting,
        final List<dynamic> list => field is TextListSetting && list.isEmpty,
        _ => false,
      };
  if (storedEmpty) return;
  if (field.required && field.nullable) {
    target[name] = null;
  } else if (field.required && field is TextListSetting) {
    // No lines is the empty list, which is a value.
    target[name] = <Object?>[];
  } else {
    target.remove(name);
  }
}

/// Whether [group] stays out of the document.
///
/// An optional group that was not stored is left out when it ends up empty.
/// So is one nobody touched that lacks a required setting: a switch or a
/// constant puts itself in, and the server would refuse the group for a
/// setting the person never meant to give.
bool _leavesOut(
  GroupSetting group,
  Map<String, Object?> written, {
  required bool wasStored,
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) {
  if (group.required || wasStored) return false;
  if (written.isEmpty) return true;
  return group.children.every(
        (child) => _isUntouched(child, values: values, initial: initial),
      ) &&
      group.children.any(
        (child) => child.required && _isLacking(written[child.path.last]),
      );
}

bool _isUntouched(
  SettingField field, {
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) =>
    !values.containsKey(field.pointer) ||
    values[field.pointer] == initial[field.pointer];

bool _isLacking(Object? value) =>
    value == null || (value is List && value.isEmpty);

/// Whether every input of a group is as it started, or holds nothing. A switch
/// holds something once it is moved.
bool _isUnfilled(
  List<SettingField> children, {
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) {
  bool untouched(SettingField child) =>
      _isUntouched(child, values: values, initial: initial);
  bool blank(SettingField child) => switch (values[child.pointer]) {
    null => true,
    final String text => child is! ChoiceSetting && text.trim().isEmpty,
    _ => false,
  };
  return children.every(untouched) ||
      children.every(
        (child) => child is SwitchSetting ? untouched(child) : blank(child),
      );
}
