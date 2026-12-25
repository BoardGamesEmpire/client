import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/home/added_shelf_name.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens the settings of one of the home page's shelves over [context]
/// (#1480), starting from [settings].
///
/// A built-in shelf has a count to set. A shelf the user added (#1481) is
/// given the [sources] it may show, and also has a title and, for random games
/// from the collection, a player count and a play time. [adding] names the
/// form for a shelf that isn't on the page yet.
///
/// Gives the settings saved, or null when it was dismissed. What the form
/// doesn't edit is as [settings] had it. It writes nothing itself: the
/// Customize home page screen, which opens it, saves them with the layout. So
/// Save closes it at once, and there is no wait to show.
///
/// A [showBgePopup]: a sheet on a phone and a dialog on a wider window.
Future<HomeShelfSettings?> showShelfForm(
  BuildContext context, {
  required HomeShelfSettings settings,
  Set<HomeShelfSource> sources = const {},
  bool adding = false,
}) {
  final l10n = GameCatalogLocalizations.of(context);
  return showBgePopup<HomeShelfSettings>(
    context,
    semanticLabel: adding && sources.isNotEmpty
        ? l10n.catalogShelfAddTitle
        : l10n.catalogShelfSettingsTitle,
    builder: (_) =>
        _ShelfForm(settings: settings, sources: sources, adding: adding),
  );
}

/// Keys on the form's fields and its button, for finders.
abstract final class ShelfFormKeys {
  static const Key source = Key('catalog.shelf_form_source');
  static const Key count = Key('catalog.shelf_form_count');
  static const Key players = Key('catalog.shelf_form_players');
  static const Key maxMinutes = Key('catalog.shelf_form_max_minutes');
  static const Key title = Key('catalog.shelf_form_title');
  static const Key submit = Key('catalog.shelf_form_submit');
}

/// The player counts offered, besides any.
const List<int> _playerChoices = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];

/// The play times offered in minutes, besides any.
const List<int> _timeChoices = [30, 60, 90, 120, 180, 240];

class _ShelfForm extends StatefulWidget {
  const _ShelfForm({
    required this.settings,
    required this.sources,
    required this.adding,
  });

  final HomeShelfSettings settings;
  final Set<HomeShelfSource> sources;
  final bool adding;

  @override
  State<_ShelfForm> createState() => _ShelfFormState();
}

class _ShelfFormState extends State<_ShelfForm> {
  /// The error on a title too long. Its value is how long it is.
  static const String _tooLong = 'tooLong';

  late final HomeShelfSettings _given = widget.settings;

  /// Whether this is the form of a shelf the user added.
  late final bool _added = widget.sources.isNotEmpty;

  /// What may be chosen: what is offered, and what is set already.
  late final List<HomeShelfSource> _sources = [
    for (final source in HomeShelfSource.values)
      if (widget.sources.contains(source) || source == _given.source) source,
  ];

  late final FormControl<HomeShelfSource> _source =
      FormControl<HomeShelfSource>(
        value: _given.source ?? _sources.firstOrNull,
      );

  late final FormControl<int> _count = FormControl<int>(value: _given.count);
  late final FormControl<int?> _players = FormControl<int?>(
    value: _given.players,
  );
  late final FormControl<int?> _maxMinutes = FormControl<int?>(
    value: _given.maxMinutes,
  );
  late final FormControl<String> _title = FormControl<String>(
    value: _given.title,
    validators: [Validators.delegate(_checkTitle)],
  );

  late final FormGroup _form = FormGroup({
    'count': _count,
    if (_added) ...{
      'source': _source,
      'players': _players,
      'maxMinutes': _maxMinutes,
      'title': _title,
    },
  });

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  /// The title as it would be saved, or null for none.
  String? get _typedTitle {
    final title = _title.value?.trim() ?? '';
    return title.isEmpty ? null : title;
  }

  /// At most [HomeShelfSettings.maxTitleLength] code points. A longer title
  /// stored already, as by a later version, is not the user's to fix unless
  /// they change it.
  Map<String, Object?>? _checkTitle(AbstractControl<dynamic> control) {
    final title = (control.value as String?)?.trim() ?? '';
    final length = title.runes.length;
    return length > HomeShelfSettings.maxTitleLength && title != _given.title
        ? {_tooLong: length}
        : null;
  }

  void _save() {
    // Still up while it closes: a second press would close the page beneath.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    if (!_form.valid) return _form.rejectSubmit();
    Navigator.of(context).pop(_chosen());
  }

  HomeShelfSettings _chosen() {
    final count = _count.value ?? _given.count;
    if (!_added) {
      return HomeShelfSettings(
        count: count,
        source: _given.source,
        title: _given.title,
        players: _given.players,
        maxMinutes: _given.maxMinutes,
      );
    }
    final source = _source.value ?? _given.source;
    final narrows = source == HomeShelfSource.collectionRandom;
    return HomeShelfSettings(
      count: count,
      source: source,
      title: _typedTitle,
      players: narrows ? _players.value : null,
      maxMinutes: narrows ? _maxMinutes.value : null,
    );
  }

  /// Any, then [choices] with [stored] among them: a value another version
  /// saved is offered, and kept unless another is chosen.
  List<BgeDropdownItem<int?>> _narrowingItems(
    List<int> choices,
    int? stored,
    String Function(int) label,
  ) => [
    BgeDropdownItem(
      value: null,
      label: GameCatalogLocalizations.of(context).catalogShelfSettingsAny,
    ),
    for (final value in {...choices, ?stored}.toList()..sort())
      BgeDropdownItem(value: value, label: label(value)),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final adding = _added && widget.adding;
    return Padding(
      // Outside the scroll view, so that it ends above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        // As a dialog it has no drag handle above the heading, so it makes
        // the room itself (#762).
        padding: EdgeInsets.only(
          left: tokens.spaceMd,
          top: BgePopupForm.maybeOf(context) == BgePopupForm.dialog
              ? tokens.spaceMd
              : 0,
          right: tokens.spaceMd,
          bottom: tokens.spaceLg,
        ),
        child: ReactiveForm(
          formGroup: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              BgeHeading(
                adding
                    ? l10n.catalogShelfAddTitle
                    : l10n.catalogShelfSettingsTitle,
                headingLevel: 1,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const BgeGap.md(),
              if (_added) ...[
                BgeDropdownField<HomeShelfSource>(
                  key: ShelfFormKeys.source,
                  formControl: _source,
                  label: l10n.catalogShelfSettingsSource,
                  // Nothing to choose between (#797).
                  readOnly: _sources.length == 1,
                  items: [
                    for (final source in _sources)
                      BgeDropdownItem(
                        value: source,
                        label: shelfSourceName(l10n, source),
                      ),
                  ],
                ),
                const BgeGap.md(),
              ],
              BgeDropdownField<int>(
                key: ShelfFormKeys.count,
                formControl: _count,
                label: l10n.catalogShelfSettingsCount,
                items: [
                  for (final count in HomeShelfSettings.counts)
                    BgeDropdownItem(
                      value: count,
                      label: l10n.catalogShelfSettingsCountChoice(count),
                    ),
                ],
              ),
              if (_added) ...[
                // Keyed, so that the fields after it keep their places as the
                // two it holds come and go.
                ReactiveValueListenableBuilder<HomeShelfSource>(
                  key: const ValueKey('narrowing'),
                  formControl: _source,
                  builder: (context, source, _) =>
                      source.value == HomeShelfSource.collectionRandom
                      ? _narrowingFields(l10n)
                      : const SizedBox.shrink(),
                ),
                const BgeGap.md(),
                BgeTextField(
                  key: ShelfFormKeys.title,
                  formControlName: 'title',
                  label: l10n.catalogShelfSettingsName,
                  textInputAction: TextInputAction.done,
                  onSubmitted: _save,
                  validationMessages: {
                    _tooLong: (length) => l10n.catalogShelfSettingsNameTooLong(
                      length as int,
                      HomeShelfSettings.maxTitleLength,
                    ),
                  },
                ),
              ],
              const BgeGap.lg(),
              BgeSubmitButton(
                key: ShelfFormKeys.submit,
                label: adding
                    ? l10n.catalogShelfAdd
                    : l10n.catalogShelfSettingsSave,
                onPressed: _save,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _narrowingFields(GameCatalogLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      const BgeGap.md(),
      BgeDropdownField<int?>(
        key: ShelfFormKeys.players,
        formControl: _players,
        label: l10n.catalogShelfSettingsPlayers,
        items: _narrowingItems(
          _playerChoices,
          _given.players,
          l10n.catalogShelfPlayers,
        ),
      ),
      const BgeGap.md(),
      BgeDropdownField<int?>(
        key: ShelfFormKeys.maxMinutes,
        formControl: _maxMinutes,
        label: l10n.catalogShelfSettingsPlayTime,
        items: _narrowingItems(
          _timeChoices,
          _given.maxMinutes,
          l10n.catalogShelfSettingsUpTo,
        ),
      ),
    ],
  );
}
