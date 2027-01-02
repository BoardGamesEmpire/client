/// Which field of a settings form each of the server's issues goes beside
/// (#1241).
library;

import 'package:models/domain.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';

const String _secrets = 'secrets.';

/// What the server ends a name with when it cut it.
const String _cut = '\u{2026}';

/// What stands for the issues the server did not list.
const String _moreIssues = 'more-issues';

/// The messages of [issues], by the field each is about, and those about no
/// field. A setting's field is keyed by its JSON pointer, and a secret's by
/// `secrets.<name>`.
({Map<String, List<String>> byField, List<String> unplaced})
placeSettingsIssues(
  SettingsFormPlan plan,
  List<String> secretNames,
  List<PluginSettingsIssue> issues,
) {
  final drawn = switch (plan) {
    SettingsWholeDocument() => const <String>{},
    SettingsFields(:final fields) => _drawn(fields).toSet(),
  };
  final byField = <String, List<String>>{};
  final unplaced = <String>[];
  for (final PluginSettingsIssue(:keyword, :path, :message) in issues) {
    final String? field;
    if (keyword == _moreIssues) {
      field = null;
    } else if (path.startsWith(_secrets)) {
      final name = _named(path.substring(_secrets.length), secretNames);
      field = name == null ? null : '$_secrets$name';
    } else if (plan is SettingsWholeDocument) {
      field = path.isEmpty || path.startsWith('/') ? '' : null;
    } else {
      field = _holding(path, drawn);
    }
    if (field == null) {
      unplaced.add(message);
    } else {
      byField.putIfAbsent(field, () => []).add(message);
    }
  }
  return (byField: byField, unplaced: unplaced);
}

Iterable<String> _drawn(List<SettingField> fields) sync* {
  for (final field in fields) {
    if (field is ConstantSetting) continue;
    yield field.pointer;
    if (field is GroupSetting) yield* _drawn(field.children);
  }
}

/// [name] itself when it is one of [names], or the one name it was cut from.
String? _named(String name, Iterable<String> names) {
  if (names.contains(name)) return name;
  if (!name.endsWith(_cut)) return null;
  final start = name.substring(0, name.length - _cut.length);
  final matches = names.where((other) => other.startsWith(start));
  return matches.length == 1 ? matches.single : null;
}

/// The field at [path], or the nearest one above it.
String? _holding(String path, Set<String> drawn) {
  if (!path.startsWith('/')) return null;
  // A cut name stands for one setting, never for what is inside one.
  final kept = path.length - _cut.length;
  final cut = _named(
    path,
    drawn.where(
      (other) => other.length > kept && !other.substring(kept).contains('/'),
    ),
  );
  if (cut != null) return cut;
  var at = path;
  while (at.isNotEmpty) {
    if (drawn.contains(at)) return at;
    at = at.substring(0, at.lastIndexOf('/'));
  }
  return null;
}
