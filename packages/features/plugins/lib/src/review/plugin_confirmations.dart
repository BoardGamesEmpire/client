import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';

/// What a name is retyped to agree to.
enum PluginRetypeKind { permission, import, package }

/// The names a review asks to have retyped, and the box to go on without the
/// advisory check, as one form (#236).
///
/// It outlives a review: [follow] keeps what was typed for each name the new
/// one still asks for, and drops the rest.
class PluginConfirmations {
  /// The box's control, there only while the review asks for it.
  static const String skipControl = 'skip';

  /// The error on a field whose text is not the name.
  static const String mismatch = 'mismatch';

  final FormGroup form = FormGroup({});

  /// Each name's control. A control can't take the name itself: a dot in one
  /// reads as a path.
  final Map<(PluginRetypeKind, String), String> _controls = {};
  int _made = 0;

  /// The control for [name], or null when the review doesn't ask for it.
  String? controlFor(PluginRetypeKind kind, String name) =>
      _controls[(kind, name)];

  /// Asks for what [review] needs confirmed, and nothing else. An installed
  /// plugin needs nothing: its review is only to read.
  void follow(PluginArtifactReview review) {
    final installed = review.installState == PluginInstallState.installed;
    final wanted = {
      if (!installed) ...[
        for (final slug in review.criticalSlugsToReenter)
          (PluginRetypeKind.permission, slug),
        for (final specifier in review.forbiddenImportsToAccept)
          (PluginRetypeKind.import, specifier),
        for (final package in review.advisoryCheck.packagesToReenter)
          (PluginRetypeKind.package, package),
      ],
    };

    for (final gone in {..._controls.keys}.difference(wanted)) {
      form.removeControl(_controls.remove(gone)!);
    }
    final added = <String, AbstractControl<dynamic>>{};
    for (final name in wanted) {
      if (_controls.containsKey(name)) continue;
      final control = _controls[name] = 'retype${_made++}';
      added[control] = FormControl<String>(
        validators: [Validators.delegate((typed) => _matches(typed, name.$2))],
      );
    }

    final skip = !installed && review.advisoryCheck.skipConfirmationRequired;
    final hasSkip = form.contains(skipControl);
    if (skip && !hasSkip) {
      added[skipControl] = FormControl<bool>(
        value: false,
        validators: [Validators.requiredTrue],
      );
    } else if (!skip && hasSkip) {
      form.removeControl(skipControl);
    }
    if (added.isNotEmpty) form.addAll(added);
  }

  static Map<String, dynamic>? _matches(
    AbstractControl<dynamic> typed,
    String name,
  ) => switch (typed.value) {
    final String text when text.trim() == name => null,
    _ => {mismatch: true},
  };

  void dispose() => form.dispose();
}
