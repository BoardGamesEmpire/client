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

/// What each field of [plan] starts with, given the [stored] document, as
/// [startingDocument] has it.
Map<String, Object?> initialSettingValues(
  SettingsFormPlan plan,
  Map<String, Object?> stored, {
  bool saved = false,
}) {
  final start = startingDocument(plan, stored, saved: saved);
  return switch (plan) {
    SettingsWholeDocument() => {'': _jsonText(start)},
    SettingsFields(:final fields) => _initialValues(fields, start),
  };
}

Map<String, Object?> _initialValues(
  List<SettingField> fields,
  Map<dynamic, dynamic> start,
) {
  final values = <String, Object?>{};
  for (final field in fields) {
    final name = field.path.last;
    final value = start[name];
    switch (field) {
      case ConstantSetting():
        break;
      case GroupSetting(:final children):
        values.addAll(
          _initialValues(children, value is Map ? value : const {}),
        );
      default:
        final holdsNone =
            !start.containsKey(name) || (value == null && field.nullable);
        values[field.pointer] =
            (holdsNone ? null : _shown(field, value)) ?? _empty(field);
    }
  }
  return values;
}

/// The document a form starts from: the [stored] one, with the defaults that
/// fill it.
///
/// Nothing stored reads as an empty document, and every default fills its
/// setting then. In a document somebody saved, an optional setting that is
/// absent was left empty, and its default would undo that. So there only a
/// setting the document must have takes its default, and a switch, which a
/// save never leaves out. A stored value of the wrong type gives way to the
/// default. Pass [saved] for an empty document known to have been saved, which
/// looks like none.
Map<String, Object?> startingDocument(
  SettingsFormPlan plan,
  Map<String, Object?> stored, {
  bool saved = false,
}) => _startingDocument(plan, stored, saved: saved).start;

/// [startingDocument], and its `base`: the same before any single setting's
/// default, which alone doesn't make a group one that was given.
({Map<String, Object?> base, Map<String, Object?> start}) _startingDocument(
  SettingsFormPlan plan,
  Map<String, Object?> stored, {
  required bool saved,
}) {
  final kept = saved || stored.isNotEmpty;
  final base = _copyMap(kept ? stored : plan.defaults);
  if (plan is! SettingsFields) return (base: base, start: base);

  for (final group in plan.fields.whereType<GroupSetting>()) {
    final name = group.path.last;
    final value = base[name];
    final present = base.containsKey(name);
    if (value is Map || (present && value == null && group.nullable)) continue;
    if (group.defaultValue case final Map<dynamic, dynamic> value
        when !kept || present || group.required) {
      base[name] = _copyMap(value);
    }
  }
  final start = _copyMap(base);
  _fillDefaults(start, plan.fields, saved: kept);
  return (base: base, start: start);
}

/// Fills [document] with the default of each of [fields] that takes one.
void _fillDefaults(
  Map<String, Object?> document,
  List<SettingField> fields, {
  required bool saved,
  bool inLeftOutGroup = false,
}) {
  for (final field in fields) {
    final name = field.path.last;
    final present = document.containsKey(name);
    final value = document[name];
    switch (field) {
      case ConstantSetting():
        break;
      case GroupSetting(:final children):
        final group = value is Map ? _copyMap(value) : <String, Object?>{};
        _fillDefaults(
          group,
          children,
          saved: saved,
          inLeftOutGroup: value is! Map && (!field.required || field.nullable),
        );
        if (value is Map || group.isNotEmpty) document[name] = group;
      default:
        final holds =
            present &&
            ((value == null && field.nullable) || _shown(field, value) != null);
        final takesDefault =
            !saved ||
            present ||
            field is SwitchSetting ||
            (field.required && !inLeftOutGroup);
        if (!holds &&
            takesDefault &&
            field.hasDefault &&
            _shown(field, field.defaultValue) != null) {
          document[name] = _copy(field.defaultValue);
        }
    }
  }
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

/// The document a save sends: what the form started from, with what it shows
/// put in. [saved] is as for [startingDocument].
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
      final (:base, start: document) = _startingDocument(
        plan,
        stored,
        saved: saved,
      );
      final initial = _initialValues(fields, document);
      _dropForbidden(document, schema);
      _write(
        document,
        fields,
        base: base,
        schema: schema,
        values: values,
        initial: initial,
      );
      return document;
  }
}

/// Whether a save leaves out [group], or sends null for it, once every field
/// in it is cleared and every switch is off. False for one that the form
/// starts without. The rest is as for [settingsDocument].
bool clearingRemoves(
  GroupSetting group,
  SettingsFormPlan plan, {
  required Map<String, Object?> schema,
  required Map<String, Object?> stored,
  bool saved = false,
}) {
  final name = group.path.first;
  if (startingDocument(plan, stored, saved: saved)[name] is! Map) return false;
  final cleared = settingsDocument(
    plan,
    schema: schema,
    stored: stored,
    values: {
      ...initialSettingValues(plan, stored, saved: saved),
      for (final child in group.children) child.pointer: _empty(child),
    },
    saved: saved,
  );
  return cleared[name] is! Map;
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
  // allowed. What else could name more is not drawn as fields.
  final closed =
      schema['additionalProperties'] == false ||
      (schema['unevaluatedProperties'] == false &&
          !schema.containsKey('additionalProperties'));
  if (!closed) return;
  final properties = schema['properties'];
  target.removeWhere(
    (name, _) => properties is! Map || !properties.containsKey(name),
  );
}

/// Puts [values] into [target], which starts as `base` with the defaults of
/// single settings filled in.
void _write(
  Map<String, Object?> target,
  List<SettingField> fields, {
  required Map<dynamic, dynamic> base,
  required Object? schema,
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) {
  for (final field in fields) {
    final name = field.path.last;
    final pointer = field.pointer;
    switch (field) {
      case GroupSetting(:final children):
        final given = base[name];
        final start = target[name];
        final group = start is Map ? _copyMap(start) : <String, Object?>{};
        final properties = schema is Map ? schema['properties'] : null;
        final groupSchema = properties is Map ? properties[name] : null;
        _dropForbidden(group, groupSchema);
        _write(
          group,
          children,
          base: given is Map ? given : const {},
          schema: groupSchema,
          values: values,
          initial: initial,
        );
        final bool gone;
        if (given is Map) {
          gone =
              (field.nullable || !field.required) &&
              _isEmptied(children, group, values: values);
        } else {
          // Null stands for the whole group until something in it is filled.
          gone =
              field.nullable &&
              (field.required || base.containsKey(name)) &&
              _isUnfilled(children, values: values, initial: initial);
        }
        final leftOut =
            gone ||
            _leavesOut(
              field,
              group,
              wasGiven: given is Map,
              values: values,
              initial: initial,
            );
        if (!leftOut) {
          target[name] = group;
        } else if (field.nullable &&
            (gone || (base.containsKey(name) && given == null))) {
          target[name] = null;
        } else {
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
/// An optional group that was not given is left out when it ends up empty.
/// So is one nobody touched that lacks a required setting: a switch or a
/// constant puts itself in, and the server would refuse the group for a
/// setting the person never meant to give.
bool _leavesOut(
  GroupSetting group,
  Map<String, Object?> written, {
  required bool wasGiven,
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) {
  if (group.required || wasGiven) return false;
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

/// Whether nothing is left in a group that was given, and it can't stay so: no
/// input holds anything, a switch being off, and the [written] group lacks a
/// setting it must have. One that holds what the form doesn't draw is not
/// empty.
bool _isEmptied(
  List<SettingField> children,
  Map<String, Object?> written, {
  required Map<String, Object?> values,
}) {
  final drawn = {for (final child in children) child.path.last};
  return written.keys.every(drawn.contains) &&
      children.every(
        (child) => child is SwitchSetting
            ? values[child.pointer] != true
            : _holdsNothing(child, values),
      ) &&
      children.any(
        (child) => child.required && !written.containsKey(child.path.last),
      );
}

bool _holdsNothing(SettingField field, Map<String, Object?> values) =>
    switch (values[field.pointer]) {
      null => true,
      final String text => field is! ChoiceSetting && text.trim().isEmpty,
      _ => false,
    };

/// Whether every input of a group is as it started, or holds nothing. A switch
/// holds something once it is moved.
bool _isUnfilled(
  List<SettingField> children, {
  required Map<String, Object?> values,
  required Map<String, Object?> initial,
}) {
  bool untouched(SettingField child) =>
      _isUntouched(child, values: values, initial: initial);
  return children.every(untouched) ||
      children.every(
        (child) => child is SwitchSetting
            ? untouched(child)
            : _holdsNothing(child, values),
      );
}
