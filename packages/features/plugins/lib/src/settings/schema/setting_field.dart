/// The settings a form draws from a plugin's schema (#1241).
library;

/// One setting as the form draws it.
sealed class SettingField {
  const SettingField({
    required this.path,
    required this.label,
    required this.required,
    this.description,
    this.nullable = false,
    this.hasDefault = false,
    this.defaultValue,
  });

  /// The setting's name, after its group's when it is in one.
  final List<String> path;

  /// The schema's title, else the setting's name.
  final String label;
  final String? description;

  /// Whether the object it is in must have it.
  final bool required;

  /// Whether the schema allows it to be null.
  final bool nullable;
  final bool hasDefault;
  final Object? defaultValue;

  /// What the setting's value is known by, and what the server names it in
  /// an issue.
  String get pointer => settingPointer(path);
}

/// A line of text, or several.
final class TextSetting extends SettingField {
  const TextSetting({
    required super.path,
    required super.label,
    required super.required,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
    this.multiline = false,
    this.format,
  });

  final bool multiline;

  /// The schema's `format`, such as `uri` or `email`.
  final String? format;
}

final class NumberSetting extends SettingField {
  const NumberSetting({
    required super.path,
    required super.label,
    required super.required,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
    this.integer = false,
    this.minimum,
    this.maximum,
    this.exclusiveMinimum,
    this.exclusiveMaximum,
  });

  final bool integer;
  final num? minimum;
  final num? maximum;
  final num? exclusiveMinimum;
  final num? exclusiveMaximum;
}

final class SwitchSetting extends SettingField {
  const SwitchSetting({
    required super.path,
    required super.label,
    required super.required,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
  });
}

/// One of a few values.
final class ChoiceSetting extends SettingField {
  const ChoiceSetting({
    required super.path,
    required super.label,
    required super.required,
    required this.options,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
  });

  /// Never null among them: no choice at all stands for that.
  final List<({Object? value, String label})> options;
}

/// A list of text, one item to a line.
final class TextListSetting extends SettingField {
  const TextListSetting({
    required super.path,
    required super.label,
    required super.required,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
  });
}

/// An object drawn as a heading over its own settings.
final class GroupSetting extends SettingField {
  const GroupSetting({
    required super.path,
    required super.label,
    required super.required,
    required this.children,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
  });

  final List<SettingField> children;
}

/// A setting that can only be one value. It is not drawn.
final class ConstantSetting extends SettingField {
  const ConstantSetting({
    required super.path,
    required super.label,
    required super.required,
    required this.value,
    super.description,
    super.nullable,
  });

  final Object? value;
}

/// Anything else, typed as JSON.
final class JsonSetting extends SettingField {
  const JsonSetting({
    required super.path,
    required super.label,
    required super.required,
    super.description,
    super.nullable,
    super.hasDefault,
    super.defaultValue,
  });
}

/// The JSON pointer of the setting at [path].
String settingPointer(List<String> path) => [
  for (final name in path)
    '/${name.replaceAll('~', '~0').replaceAll('/', '~1')}',
].join();
