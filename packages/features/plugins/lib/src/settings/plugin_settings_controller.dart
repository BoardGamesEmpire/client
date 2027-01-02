import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:models/domain.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:plugins/src/settings/schema/settings_document.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';
import 'package:plugins/src/settings/schema/settings_issue_paths.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';

/// The errors a settings field can have, by the keys a form's controls carry.
abstract final class SettingErrors {
  static const String missing = ValidationMessage.required;
  static const String number = 'number';
  static const String integer = 'integer';
  static const String minimum = 'minimum';
  static const String maximum = 'maximum';
  static const String exclusiveMinimum = 'exclusiveMinimum';
  static const String exclusiveMaximum = 'exclusiveMaximum';
  static const String json = 'json';
  static const String notObject = 'notObject';
  static const String emptySecret = 'emptySecret';

  /// The server's own words, which are the error's value.
  static const String server = 'server';
}

/// What is to happen to a secret.
enum SecretEdit {
  /// A saved value stays, and nothing is sent.
  keep,

  /// A value is being typed, over a saved one or where there is none.
  replace,

  /// The saved value is cleared.
  remove,
}

const DeepCollectionEquality _documents = DeepCollectionEquality();

/// The choice item that stands for no value.
const int notSetChoice = -1;

/// What the secrets' targets and controls start with.
const String _secretTarget = 'secrets.';

/// What a settings form holds: its controls, what happens to each secret, and
/// what the server said about a save (#1241).
///
/// A page keeps one for as long as it shows one read of the settings, and
/// makes the next from it with `carryFrom`, which keeps what was typed. One
/// over settings that the page has saved is [saved]: an empty document reads
/// like none, and the defaults would fill what was just emptied.
/// Dispose of the old one only once no form draws it.
final class PluginSettingsController extends ChangeNotifier {
  PluginSettingsController(
    this.settings, {
    this.saved = false,
    PluginSettingsController? carryFrom,
  }) : plan = planSettingsForm(settings) {
    _decimalMark = carryFrom?._decimalMark ?? '.';
    _start = startingDocument(plan, settings.config, saved: saved);
    _initial = initialSettingValues(plan, settings.config, saved: saved);
    for (final field in _inputs) {
      _controls[field.pointer] = _controlOf(field);
    }
    for (final secret in settings.secrets) {
      _secretEdits[secret.name] = secret.isSet
          ? SecretEdit.keep
          : SecretEdit.replace;
      _controls['$_secretTarget${secret.name}'] = _secretControl(secret);
    }
    // A setting's name may hold a dot, which a control's name can't.
    form = FormGroup({
      for (final (index, control) in _controls.values.indexed)
        'c$index': control,
    });
    _names.addAll({
      for (final (index, target) in _controls.keys.indexed) target: 'c$index',
    });
    _started = _current();
    if (carryFrom != null) _carry(carryFrom);
    _seen = _current();
    _changes = form.valueChanges.listen((_) => _onEdit());
  }

  final PluginSettings settings;

  /// Whether the document is known to have been saved, even an empty one.
  final bool saved;

  /// How the settings are drawn.
  final SettingsFormPlan plan;

  late final FormGroup form;

  late final StreamSubscription<Object?> _changes;
  final ValueNotifier<int> _edits = ValueNotifier(0);

  /// The document the fields started from.
  late final Map<String, Object?> _start;

  /// What each field started with.
  late final Map<String, Object?> _initial;

  /// The control of each setting and secret, by its target: a setting's JSON
  /// pointer, or `secrets.<name>`.
  final Map<String, FormControl<Object?>> _controls = {};
  final Map<String, String> _names = {};

  /// What each control started with, and what it held when last looked at.
  late final Map<String, Object?> _started;
  late Map<String, Object?> _seen;

  final Map<String, SecretEdit> _secretEdits = {};

  /// The server's words about what has no field to show them.
  final Map<String, String> _notes = {};
  List<String> _unplaced = const [];

  /// The targets the last [showIssues] flagged, and whether a form has yet to
  /// move to them.
  List<String> _flagged = const [];
  bool _unshown = false;

  final Map<String, FocusNode> _areas = {};

  late String _decimalMark;

  /// The settings to draw, in order. The whole document is one of them.
  late final List<SettingField> fields = switch (plan) {
    SettingsFields(:final fields) => fields,
    SettingsWholeDocument() => const [
      JsonSetting(path: [], label: '', required: false),
    ],
  };

  /// The settings that take input: a group's own, and no constant.
  late final List<SettingField> _inputs = [
    for (final field in fields)
      if (field is GroupSetting)
        ...field.children.where((child) => child is! ConstantSetting)
      else if (field is! ConstantSetting)
        field,
  ];

  /// Whether there is a setting or a secret to show.
  bool get hasFields => _inputs.isNotEmpty || settings.secrets.isNotEmpty;

  /// Whether anything is entered other than what the server has: a setting, a
  /// secret's value, or that a saved one is to be cleared.
  bool get edited =>
      _changedSecrets().isNotEmpty ||
      _inputs.any(
        (field) => _controls[field.pointer]!.value != _started[field.pointer],
      );

  /// Tells of every edit, a secret's buttons included.
  Listenable get edits => _edits;

  /// The server's messages that belong to no field.
  List<String> get unplacedIssues => _unplaced;

  /// Whether there is anything a save could send. With no field, a document
  /// may still have to be saved, or hold what the schema no longer allows, or
  /// lack a constant.
  bool get savable =>
      hasFields || settings.documentRequired || _changesDocument(_document());

  /// Whether [choice] can be put back to no value: where it may be absent or
  /// null, or its group may.
  bool offersNotSet(ChoiceSetting choice) =>
      !choice.required || choice.nullable || _mayStayOut(choice.path);

  late final Set<String> _removable = {
    for (final group in fields.whereType<GroupSetting>())
      if (clearingRemoves(
        group,
        plan,
        schema: settings.schema,
        stored: settings.config,
        saved: saved,
      ))
        group.pointer,
  };

  /// Whether clearing everything in [group] takes it out of the settings.
  bool isRemovable(GroupSetting group) => _removable.contains(group.pointer);

  /// The name in [form] of the control of [target].
  String controlName(String target) => _names[target]!;

  /// The server's message about [target], where its field has no error of
  /// its own to show it in.
  String? noteOf(String target) => _notes[target];

  /// Whether the last [showIssues] was about a setting or a secret.
  bool get flagsSettings => _flagged.isNotEmpty;

  /// Every target an issue can be placed at, in the order the form draws them.
  Iterable<String> get _drawnTargets sync* {
    for (final field in fields) {
      yield field.pointer;
      if (field is GroupSetting) {
        yield* field.children.map((child) => child.pointer);
      }
    }
    for (final secret in settings.secrets) {
      yield '$_secretTarget${secret.name}';
    }
  }

  /// The targets [showIssues] flagged, first drawn first, for the form to move
  /// to: empty once taken.
  List<String> takeFlagged() {
    if (!_unshown) return const [];
    _unshown = false;
    return _flagged;
  }

  /// Whether the server's message about [target] is its field's error.
  bool hasErrorLine(String target) =>
      _controls.containsKey(target) && _showsErrors(target);

  /// The node round what draws a message that is no field's error, for the
  /// form to find the control there.
  FocusNode areaOf(String target) => _areas[target] ??= FocusNode(
    debugLabel: 'Setting $target',
    canRequestFocus: false,
    skipTraversal: true,
  );

  SecretEdit secretEditOf(String name) => _secretEdits[name]!;

  /// Moves the secret [name] to [edit], dropping what was typed for it.
  void setSecretEdit(String name, SecretEdit edit) {
    final target = '$_secretTarget$name';
    _secretEdits[name] = edit;
    _controls[target]!
      ..value = ''
      ..markAsUntouched()
      ..updateValueAndValidity();
    _notes.remove(target);
    _unplaced = const [];
    _unshown = false;
    _seen = _current();
    _edits.value++;
    notifyListeners();
  }

  /// Writes numbers with [mark], the app locale's decimal mark, and reads them
  /// with it.
  void useDecimalMark(String mark) {
    if (mark == _decimalMark) return;
    final old = _decimalMark;
    _decimalMark = mark;
    for (final field in _inputs.whereType<NumberSetting>()) {
      final target = field.pointer;
      final control = _controls[target]! as FormControl<String>;
      final typed = control.value ?? '';
      final untouched = typed == _started[target];
      final text = untouched
          ? _numberText(_initial[target] as num?)
          : typed.replaceAll(old, mark);
      if (untouched) _started[target] = text;
      _seen[target] = text;
      control.value = text;
    }
  }

  /// What a save would send, or null when the form refuses it, with its
  /// errors shown and the first one focused.
  PluginSettingsWrite? submit() {
    _notes.clear();
    _unplaced = const [];
    _flagged = const [];
    _unshown = false;
    // Drops what the server said of the last save.
    for (final control in _controls.values) {
      control.updateValueAndValidity();
    }
    final document = _document();
    _demandFilledGroups(document);
    _seen = _current();
    notifyListeners();
    if (form.invalid) {
      form.rejectSubmit();
      return null;
    }
    final sendsDocument =
        settings.documentRequired ||
        switch (plan) {
          SettingsFields(:final fields) =>
            fields.isNotEmpty || _changesDocument(document),
          SettingsWholeDocument() => true,
        };
    return PluginSettingsWrite(
      config: sendsDocument ? document : null,
      secrets: _changedSecrets(),
    );
  }

  Map<String, Object?> _document() => settingsDocument(
    plan,
    schema: settings.schema,
    stored: settings.config,
    values: _values(),
    saved: saved,
  );

  bool _changesDocument(Map<String, Object?> document) =>
      !_documents.equals(document, settings.config);

  /// Shows what the server says is wrong with a save.
  void showIssues(List<PluginSettingsIssue> issues) {
    final placed = placeSettingsIssues(
      plan,
      [for (final secret in settings.secrets) secret.name],
      issues,
    );
    _seen = _current();
    _notes.clear();
    _unplaced = placed.unplaced;
    _flagged = [..._drawnTargets.where(placed.byField.containsKey)];
    _unshown = _flagged.isNotEmpty;
    for (final MapEntry(key: target, value: messages)
        in placed.byField.entries) {
      final message = messages.join('\n');
      final control = _controls[target];
      if (control != null && _showsErrors(target)) {
        control
          ..setErrors({SettingErrors.server: message}, markAsDirty: false)
          ..markAsTouched();
      } else {
        _notes[target] = message;
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    _edits.dispose();
    form.dispose();
    for (final node in _areas.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// Whether the field of [target] draws its control's error: a switch has
  /// nowhere to, and a secret only while a value is typed.
  bool _showsErrors(String target) {
    if (target.startsWith(_secretTarget)) {
      final name = target.substring(_secretTarget.length);
      return _secretEdits[name] == SecretEdit.replace;
    }
    return _inputs.any(
      (field) => field.pointer == target && field is! SwitchSetting,
    );
  }

  FormControl<Object?> _controlOf(SettingField field) {
    final initial = _initial[field.pointer];
    // A group that may stay out demands nothing until it is filled in.
    final demanded =
        field.required && !field.nullable && !_mayStayOut(field.path);
    final missing = [
      if (demanded)
        Validators.delegate(
          (control) => _lacksValue(field, control)
              ? {SettingErrors.missing: true}
              : null,
        ),
    ];

    return switch (field) {
      SwitchSetting() => FormControl<bool>(value: initial == true),
      ChoiceSetting() => FormControl<int>(
        value: _choiceIndex(field, initial),
        validators: missing,
      ),
      NumberSetting() => FormControl<String>(
        value: _numberText(initial as num?),
        validators: [
          Validators.delegate(
            (control) => _checkNumber(field, control, demanded: demanded),
          ),
        ],
      ),
      JsonSetting(:final path) => FormControl<String>(
        value: initial as String? ?? '',
        validators: [
          ...missing,
          Validators.delegate(
            (control) => _checkJson(control, object: path.isEmpty),
          ),
        ],
      ),
      // No lines is an empty list, which the server judges.
      TextListSetting() => FormControl<String>(
        value: initial as String? ?? '',
      ),
      _ => FormControl<String>(
        value: initial as String? ?? '',
        validators: missing,
      ),
    };
  }

  FormControl<String> _secretControl(PluginSecretField secret) =>
      FormControl<String>(
        value: '',
        validators: [
          Validators.delegate((control) {
            // Typed over a saved one, and never trimmed.
            final empty =
                secret.isSet &&
                _secretEdits[secret.name] == SecretEdit.replace &&
                (control.value as String? ?? '').isEmpty;
            return empty ? {SettingErrors.emptySecret: true} : null;
          }),
        ],
      );

  /// Whether [control] holds no value for [field]. A text the document or the
  /// schema already has is one, even an empty one, until it is changed.
  bool _lacksValue(SettingField field, AbstractControl<dynamic> control) {
    final Object? value = control.value;
    if (value is! String) return value == null || value == notSetChoice;
    if (value.trim().isNotEmpty) return false;
    return !(field is TextSetting &&
        value == _initial[field.pointer] &&
        _startsWith(field.path));
  }

  /// Whether the document the form started from has a setting at [path].
  bool _startsWith(List<String> path) {
    Object? within = _start;
    for (final name in path) {
      if (within is! Map || !within.containsKey(name)) return false;
      within = within[name];
    }
    return true;
  }

  /// Whether the setting at [path] is in a group the document may leave out,
  /// or write as null.
  bool _mayStayOut(List<String> path) =>
      path.length > 1 &&
      fields.any(
        (field) =>
            field is GroupSetting &&
            field.path.first == path.first &&
            (!field.required || field.nullable),
      );

  /// Marks what a group that may stay out lacks, once it is going into the
  /// document.
  void _demandFilledGroups(Map<String, Object?> document) {
    for (final field in _inputs) {
      if (!field.required || field.nullable || !_mayStayOut(field.path)) {
        continue;
      }
      if (field is SwitchSetting || field is TextListSetting) continue;
      if (document[field.path.first] is! Map) continue;
      final control = _controls[field.pointer]!;
      if (_lacksValue(field, control)) {
        control.setErrors({SettingErrors.missing: true}, markAsDirty: false);
      }
    }
  }

  int? _choiceIndex(ChoiceSetting field, Object? value) {
    final index = field.options.indexWhere((option) => option.value == value);
    if (value != null && index >= 0) return index;
    return offersNotSet(field) ? notSetChoice : null;
  }

  String _numberText(num? number) {
    if (number == null) return '';
    var text = '$number';
    if (text.endsWith('.0')) text = text.substring(0, text.length - 2);
    return text.replaceFirst('.', _decimalMark);
  }

  /// The number [text] writes: an optional minus, digits and at most one
  /// decimal mark. Null for anything else, grouping marks included, so that
  /// one thousand is never read as one.
  num? _parseNumber(String text, {required bool integer}) {
    final mark = RegExp.escape(_decimalMark);
    if (!RegExp('^-?[0-9]*($mark[0-9]*)?\$').hasMatch(text)) return null;
    if (!text.contains(RegExp('[0-9]'))) return null;
    final number = num.tryParse(text.replaceFirst(_decimalMark, '.'));
    if (number == null || !number.isFinite) return null;
    if (!integer) return number;
    // Past this, an integer can't be held exactly on the web.
    if (number != number.truncate() || number.abs() > 9007199254740991) {
      return null;
    }
    return number.toInt();
  }

  /// The number [field] holds: null when empty, and the text itself when it
  /// writes none. Blanks round it, as a paste can bring, are no part of it.
  Object? _numberIn(NumberSetting field, String text) {
    if (text.trim().isEmpty) return null;
    // An untouched one keeps its value, however large.
    final initial = _initial[field.pointer];
    if (initial != null && text == _numberText(initial as num)) return initial;
    return _parseNumber(text.trim(), integer: field.integer) ?? text;
  }

  Map<String, dynamic>? _checkNumber(
    NumberSetting field,
    AbstractControl<dynamic> control, {
    required bool demanded,
  }) {
    final number = _numberIn(field, control.value as String? ?? '');
    if (number == null) {
      return demanded ? {SettingErrors.missing: true} : null;
    }
    if (number is! num) {
      return {
        if (field.integer)
          SettingErrors.integer: true
        else
          SettingErrors.number: _decimalMark,
      };
    }
    if (field.minimum case final limit? when number < limit) {
      return {SettingErrors.minimum: _numberText(limit)};
    }
    if (field.exclusiveMinimum case final limit? when number <= limit) {
      return {SettingErrors.exclusiveMinimum: _numberText(limit)};
    }
    if (field.maximum case final limit? when number > limit) {
      return {SettingErrors.maximum: _numberText(limit)};
    }
    if (field.exclusiveMaximum case final limit? when number >= limit) {
      return {SettingErrors.exclusiveMaximum: _numberText(limit)};
    }
    return null;
  }

  static Map<String, dynamic>? _checkJson(
    AbstractControl<dynamic> control, {
    required bool object,
  }) {
    final text = control.value as String? ?? '';
    if (text.trim().isEmpty) return null;
    final parsed = parseSettingJson(text);
    if (parsed == null) return {SettingErrors.json: true};
    return object && parsed.value is! Map
        ? {SettingErrors.notObject: true}
        : null;
  }

  Map<String, Object?> _values() => {
    for (final field in _inputs)
      field.pointer: _valueOf(field, _controls[field.pointer]!.value),
  };

  Object? _valueOf(SettingField field, Object? held) => switch (field) {
    NumberSetting() => _numberIn(field, held as String? ?? ''),
    ChoiceSetting(:final options) =>
      held is int && held >= 0 && held < options.length
          ? options[held].value
          : null,
    SwitchSetting() => held == true,
    _ => held as String? ?? '',
  };

  Map<String, String?> _changedSecrets() {
    final changed = <String, String?>{};
    for (final secret in settings.secrets) {
      final value =
          _controls['$_secretTarget${secret.name}']!.value as String? ?? '';
      switch (_secretEdits[secret.name]!) {
        case SecretEdit.keep:
          break;
        case SecretEdit.remove:
          changed[secret.name] = null;
        case SecretEdit.replace:
          if (value.isNotEmpty) changed[secret.name] = value;
      }
    }
    return changed;
  }

  /// Takes over what was typed into [old], wherever this form still draws the
  /// same kind of field.
  void _carry(PluginSettingsController old) {
    bool edited(String target) =>
        old._controls[target]!.value != old._started[target];

    final before = {for (final field in old._inputs) field.pointer: field};
    for (final field in _inputs) {
      final target = field.pointer;
      final was = before[target];
      if (was == null || was.runtimeType != field.runtimeType) continue;
      if (!edited(target)) continue;
      var typed = old._controls[target]!.value;
      // A choice is held by its place among the options, which may move.
      if (field is ChoiceSetting && was is ChoiceSetting) {
        final value = old._valueOf(was, typed);
        typed = _choiceIndex(field, value);
        // Gone from the options, so what the server holds stands.
        if (value != null && (typed == null || typed == notSetChoice)) {
          continue;
        }
      }
      _controls[target]!.value = typed;
    }

    for (final secret in settings.secrets) {
      final edit = old._secretEdits[secret.name];
      if (edit == null) continue;
      final target = '$_secretTarget${secret.name}';
      final typed = old._controls[target]!.value as String? ?? '';
      if (edit == SecretEdit.remove) {
        if (secret.isSet && !secret.required) {
          _secretEdits[secret.name] = SecretEdit.remove;
        }
        continue;
      }
      // A value being typed over a saved one is kept, even while empty.
      final replacing =
          edit == SecretEdit.replace &&
          old.settings.secrets.any(
            (other) => other.name == secret.name && other.isSet,
          );
      if (typed.isEmpty && !replacing) continue;
      _secretEdits[secret.name] = SecretEdit.replace;
      _controls[target]!.value = typed;
    }
  }

  Map<String, Object?> _current() => {
    for (final MapEntry(:key, :value) in _controls.entries) key: value.value,
  };

  /// Retires what the server said, as soon as what it was about is edited.
  void _onEdit() {
    final now = _current();
    final changed = [
      for (final MapEntry(:key, :value) in now.entries)
        if (value != _seen[key]) key,
    ];
    if (changed.isEmpty) return;
    _seen = now;
    // Whoever is typing has found their place.
    _unshown = false;
    _edits.value++;
    final before = _notes.length;
    _notes.removeWhere(
      (target, _) => changed.any(
        (edited) => edited == target || edited.startsWith('$target/'),
      ),
    );
    if (before == _notes.length && _unplaced.isEmpty) return;
    _unplaced = const [];
    notifyListeners();
  }
}
