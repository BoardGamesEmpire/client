import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';

/// Whether the caller may edit [game]'s details (#1290): `update` on games
/// with extent [AccessExtent.all], or with [AccessExtent.some] on a game
/// [userId] created. Unknown access allows nothing.
///
/// [AccessExtent.some] says the client never re-checks the server's
/// condition. This does, on purpose: the server scopes `update:game:own` by
/// `createdById`, and the Edit action must stay hidden on a game the caller
/// can't change, rather than end in a refusal. If the server adds conditions
/// (backend#692), Edit can still show and the save be refused.
bool mayEditGame(
  CallerAccess access,
  Game game, {
  required String? userId,
}) => switch (access.extentOf(ResourceType.game, AccessAction.update)) {
  AccessExtent.all => true,
  AccessExtent.some => userId != null && game.createdById == userId,
  AccessExtent.none => false,
};

/// The names of [buildGameEditForm]'s controls. Every one holds a `String`;
/// the numbers are parsed by [gameEditPatchOf].
abstract final class GameEditControls {
  static const title = 'title';
  static const subtitle = 'subtitle';
  static const description = 'description';
  static const image = 'image';
  static const thumbnail = 'thumbnail';
  static const publishYear = 'publishYear';
  static const minPlayers = 'minPlayers';
  static const maxPlayers = 'maxPlayers';
  static const minPlayTime = 'minPlayTime';
  static const maxPlayTime = 'maxPlayTime';
  static const minAge = 'minAge';
  static const complexity = 'complexity';
}

/// The errors [buildGameEditForm]'s controls carry, besides reactive_forms'
/// own `ValidationMessage.required` on a blank title.
abstract final class GameEditErrors {
  /// Not a whole number above 0 and at most [gameIntMax].
  static const wholeNumber = 'wholeNumber';

  /// Complexity that isn't a number above 0.
  static const positiveNumber = 'positiveNumber';

  /// On a maximum below its minimum, with `{'min': n}`, n the minimum.
  static const notBelowMin = 'notBelowMin';

  /// A description longer than [gameDescriptionMaxLength].
  static const tooLong = 'tooLong';

  /// An image or thumbnail that isn't an absolute `http` or `https` URL with
  /// a host.
  static const webAddress = 'webAddress';
}

/// The most a description may hold, in UTF-16 units: Dart's `String.length`,
/// which is how the server counts it (#1290).
const int gameDescriptionMaxLength = 20000;

/// The largest whole number the server stores in a game's number fields.
const int gameIntMax = 2147483647;

/// The edit form for [game]'s details (#1290), each control seeded from the
/// game: a number as its decimal string, a missing value as `''`.
///
/// The title is always required, and each maximum (players, play time) must
/// be at least its minimum. The other checks (whole numbers, complexity,
/// URLs, the description's cap) apply only to a field a save would send:
/// one whose value differs from the one it was seeded with, as
/// [gameEditPatchOf] compares them, so `00` for a stored 0 or an address
/// with spaces round it is no change either. `PATCH /games/:id` checks only the
/// fields it is sent, and a field left as stored isn't sent, while imports
/// store values the route would refuse, such as year 0, a negative year for
/// an ancient game, or age 0. Checking those untouched would block every
/// save of the game, such as one that only adds its missing image. The
/// range check stays on, because the server checks it against the stored
/// values on every edit. It compares any pair of integers, 0 and negatives
/// included, since imports store such pairs (a maximum of 0 players under a
/// minimum of 1) and the server refuses every save of them. It skips a side
/// that is empty or isn't an integer, which shows its own error.
FormGroup buildGameEditForm(Game game) {
  FormControl<String> field(
    String seeded, [
    _Check? check,
    bool Function(String text)? same,
  ]) => FormControl<String>(
    value: seeded,
    validators: [?_whenChanged(seeded, check, same)],
  );

  // As [gameEditPatchOf] compares them.
  FormControl<String> whole(int? stored) => field(
    _textOf(stored),
    _wholeNumber,
    (text) => _sameNumber(_wholeNumberOf(text), stored),
  );
  FormControl<String> address(String? stored) => field(
    _textOf(stored),
    _webAddress,
    (text) => text.trim() == _textOf(stored),
  );

  return FormGroup(
    {
      GameEditControls.title: FormControl<String>(
        value: game.title,
        validators: [Validators.required],
      ),
      GameEditControls.subtitle: field(_textOf(game.subtitle)),
      GameEditControls.description: field(
        _textOf(game.description),
        _notTooLong,
      ),
      GameEditControls.image: address(game.image),
      GameEditControls.thumbnail: address(game.thumbnail),
      GameEditControls.publishYear: whole(game.publishYear),
      GameEditControls.minPlayers: whole(game.minPlayers),
      GameEditControls.maxPlayers: whole(game.maxPlayers),
      GameEditControls.minPlayTime: whole(game.minPlayTime),
      GameEditControls.maxPlayTime: whole(game.maxPlayTime),
      GameEditControls.minAge: whole(game.minAge),
      GameEditControls.complexity: field(
        _textOf(game.complexity),
        _positiveNumber,
        (text) => _sameNumber(_numberOf(text), game.complexity),
      ),
    },
    validators: [
      _notBelowMin(GameEditControls.minPlayers, GameEditControls.maxPlayers),
      _notBelowMin(GameEditControls.minPlayTime, GameEditControls.maxPlayTime),
    ],
  );
}

/// The patch a save of [form] sends for [original] (#1290): only the fields
/// that changed, with each one emptied named in [GameEditPatch.clear].
///
/// - A field still as seeded is no change, whatever the rules below say of
///   its value.
/// - The title is sent trimmed, and spaces added round it are no change. It
///   is compared with the title as stored, so a stored title's stray spaces
///   can be typed away.
/// - The image and thumbnail are trimmed too: a pasted address often
///   carries a space at either end. The other strings go as typed. A string
///   of only whitespace counts as empty.
/// - A number is a change when its value is: `02` for a stored 2 is none.
///   Complexity takes a decimal comma as well as a point.
/// - An empty thumbnail takes the image when the image is a URL the form
///   takes, as the thumbnail's field says: a stored image with no
///   thumbnail fills it on any save, one with nothing else changed
///   included. A stored image that isn't such a URL is never copied into a
///   thumbnail the user left alone.
///
/// [form] must be one [buildGameEditForm] made for [original], and valid:
/// throws [ArgumentError] otherwise.
GameEditPatch gameEditPatchOf(FormGroup form, Game original) {
  if (!form.valid) {
    throw ArgumentError.value(form, 'form', 'is not valid');
  }
  String typed(String name) => (form.control(name).value as String?) ?? '';

  final clear = <ClearableGameField>{};

  String? text(ClearableGameField field, String now, String? stored) {
    final sent = _blankToNull(now);
    if (sent == _blankToNull(stored)) return null;
    if (sent == null) clear.add(field);
    return sent;
  }

  // A number still as seeded is no change, even one this form's own parse
  // wouldn't take, such as a negative year.
  T? number<T extends num>(
    ClearableGameField field,
    String name,
    T? stored,
    T? Function(String text) parse,
  ) {
    final text = typed(name);
    if (text == _textOf(stored)) return null;
    final now = parse(text);
    if (now == stored) return null;
    if (now == null) clear.add(field);
    return now;
  }

  int? whole(ClearableGameField field, String name, int? stored) =>
      number(field, name, stored, _wholeNumberOf);

  final titleTyped = typed(GameEditControls.title);
  final titleNow = titleTyped.trim();
  final title = titleTyped == original.title || titleNow == original.title
      ? null
      : titleNow;

  // An address still as seeded is no change, even with stray spaces stored
  // round it; one typed is trimmed.
  String? address(ClearableGameField field, String name, String? stored) {
    final now = typed(name);
    if (now == _textOf(stored)) return null;
    return text(field, now.trim(), stored);
  }

  final imageNow = typed(GameEditControls.image).trim();
  final thumbnailNow = typed(GameEditControls.thumbnail).trim();

  final rest = GameEditPatch(
    title: title,
    subtitle: text(
      ClearableGameField.subtitle,
      typed(GameEditControls.subtitle),
      original.subtitle,
    ),
    description: text(
      ClearableGameField.description,
      typed(GameEditControls.description),
      original.description,
    ),
    image: address(
      ClearableGameField.image,
      GameEditControls.image,
      original.image,
    ),
    publishYear: whole(
      ClearableGameField.publishYear,
      GameEditControls.publishYear,
      original.publishYear,
    ),
    minPlayers: whole(
      ClearableGameField.minPlayers,
      GameEditControls.minPlayers,
      original.minPlayers,
    ),
    maxPlayers: whole(
      ClearableGameField.maxPlayers,
      GameEditControls.maxPlayers,
      original.maxPlayers,
    ),
    minPlayTime: whole(
      ClearableGameField.minPlayTime,
      GameEditControls.minPlayTime,
      original.minPlayTime,
    ),
    maxPlayTime: whole(
      ClearableGameField.maxPlayTime,
      GameEditControls.maxPlayTime,
      original.maxPlayTime,
    ),
    minAge: whole(
      ClearableGameField.minAge,
      GameEditControls.minAge,
      original.minAge,
    ),
    complexity: number(
      ClearableGameField.complexity,
      GameEditControls.complexity,
      original.complexity,
      _numberOf,
    ),
    clear: clear,
  );

  // The thumbnail follows the image when left empty (#1290), if the image
  // is a URL the form takes.
  final follows =
      _blankToNull(thumbnailNow) == null && _webAddress(imageNow) == null;
  final thumbnail = follows
      ? text(ClearableGameField.thumbnail, imageNow, original.thumbnail)
      : address(
          ClearableGameField.thumbnail,
          GameEditControls.thumbnail,
          original.thumbnail,
        );
  final patch = rest._withThumbnail(thumbnail, clear);
  return patch.isEmpty ? const GameEditPatch() : patch;
}

/// Whether [live], the game read after a save whose answer never came,
/// shows [patch] landed (#1290). A save is one write, so it landed whole or
/// not at all.
///
/// Each field the patch sets is as sent, and each it clears is empty. The
/// description is the exception: the server sanitizes what it stores, so
/// one that is no longer [opening]'s counts as landed too.
bool gameEditPatchLanded(
  GameEditPatch patch, {
  required Game live,
  required Game opening,
}) {
  // A field set is as sent, one cleared is empty, and one left alone says
  // nothing.
  bool as(Object? sent, Object? stored, [ClearableGameField? field]) {
    if (sent != null) return sent == stored;
    return field == null || !patch.clear.contains(field) || stored == null;
  }

  final description = patch.description;
  final descriptionLanded = description != null
      ? live.description == description ||
            live.description != opening.description
      : !patch.clear.contains(ClearableGameField.description) ||
            live.description == null;

  return descriptionLanded &&
      as(patch.title, live.title) &&
      as(patch.subtitle, live.subtitle, ClearableGameField.subtitle) &&
      as(patch.image, live.image, ClearableGameField.image) &&
      as(patch.thumbnail, live.thumbnail, ClearableGameField.thumbnail) &&
      as(patch.publishYear, live.publishYear, ClearableGameField.publishYear) &&
      as(patch.minPlayers, live.minPlayers, ClearableGameField.minPlayers) &&
      as(patch.maxPlayers, live.maxPlayers, ClearableGameField.maxPlayers) &&
      as(patch.minPlayTime, live.minPlayTime, ClearableGameField.minPlayTime) &&
      as(patch.maxPlayTime, live.maxPlayTime, ClearableGameField.maxPlayTime) &&
      as(patch.minAge, live.minAge, ClearableGameField.minAge) &&
      as(patch.complexity, live.complexity, ClearableGameField.complexity);
}

/// What a save of the game edit form sends (#1290): each field that
/// changed, and in [clear] each one emptied. A null field is left alone.
final class GameEditPatch extends Equatable {
  const GameEditPatch({
    this.title,
    this.subtitle,
    this.description,
    this.image,
    this.thumbnail,
    this.publishYear,
    this.minPlayers,
    this.maxPlayers,
    this.minPlayTime,
    this.maxPlayTime,
    this.minAge,
    this.complexity,
    this.clear = const {},
  });

  final String? title;
  final String? subtitle;
  final String? description;
  final String? image;
  final String? thumbnail;
  final int? publishYear;
  final int? minPlayers;
  final int? maxPlayers;
  final int? minPlayTime;
  final int? maxPlayTime;
  final int? minAge;
  final double? complexity;

  /// The fields emptied, sent as `null`.
  final Set<ClearableGameField> clear;

  /// Whether nothing changed, so there is nothing to send.
  bool get isEmpty => props.every(
    (prop) => prop == null || (prop is Set && prop.isEmpty),
  );

  GameEditPatch _withThumbnail(
    String? thumbnail,
    Set<ClearableGameField> clear,
  ) => GameEditPatch(
    title: title,
    subtitle: subtitle,
    description: description,
    image: image,
    thumbnail: thumbnail,
    publishYear: publishYear,
    minPlayers: minPlayers,
    maxPlayers: maxPlayers,
    minPlayTime: minPlayTime,
    maxPlayTime: maxPlayTime,
    minAge: minAge,
    complexity: complexity,
    clear: Set.unmodifiable(clear),
  );

  @override
  List<Object?> get props => [
    title,
    subtitle,
    description,
    image,
    thumbnail,
    publishYear,
    minPlayers,
    maxPlayers,
    minPlayTime,
    maxPlayTime,
    minAge,
    complexity,
    clear,
  ];
}

/// A check of a control's text: its errors, or null when it passes.
typedef _Check = Map<String, Object?>? Function(String text);

/// [check], run only while the control holds something other than [seeded],
/// and other than what [same] takes for it. See [buildGameEditForm].
Validator<dynamic>? _whenChanged(
  String seeded,
  _Check? check, [
  bool Function(String text)? same,
]) => check == null
    ? null
    : Validators.delegate((control) {
        final text = (control.value as String?) ?? '';
        if (text == seeded || (same?.call(text) ?? false)) return null;
        return check(text);
      });

/// Whether [typed], parsed, is [stored]: a number that doesn't parse is
/// never the same.
bool _sameNumber(num? typed, num? stored) => typed != null && typed == stored;

String _textOf(Object? stored) => stored == null ? '' : '$stored';

String? _blankToNull(String? text) =>
    text == null || text.trim().isEmpty ? null : text;

final _digits = RegExp(r'^\d+$');

/// [text] as a whole number, or null when empty or not one. Digits only, so
/// neither a sign nor `0x` gets through.
int? _wholeNumberOf(String text) {
  final trimmed = text.trim();
  return _digits.hasMatch(trimmed) ? int.tryParse(trimmed) : null;
}

/// [text] as an integer of any sign, or null when empty or not one.
int? _integerOf(String? text) => int.tryParse((text ?? '').trim());

/// [text] as a finite number, or null when empty or not one. A single
/// comma is a decimal separator, as a comma-region number pad offers only
/// that; a comma with a point, or a second comma, is not a number.
double? _numberOf(String text) {
  var trimmed = text.trim();
  if (trimmed.contains(',')) {
    if (trimmed.contains('.') ||
        trimmed.indexOf(',') != trimmed.lastIndexOf(',')) {
      return null;
    }
    trimmed = trimmed.replaceFirst(',', '.');
  }
  final number = double.tryParse(trimmed);
  return number != null && number.isFinite ? number : null;
}

Map<String, Object?>? _wholeNumber(String text) {
  if (text.trim().isEmpty) return null;
  final number = _wholeNumberOf(text);
  return number == null || number <= 0 || number > gameIntMax
      ? const {GameEditErrors.wholeNumber: true}
      : null;
}

Map<String, Object?>? _positiveNumber(String text) {
  if (text.trim().isEmpty) return null;
  final number = _numberOf(text);
  return number == null || number <= 0
      ? const {GameEditErrors.positiveNumber: true}
      : null;
}

/// Blank text is a clear, which sends nothing to count, however long.
Map<String, Object?>? _notTooLong(String text) =>
    text.length > gameDescriptionMaxLength && text.trim().isNotEmpty
    ? const {GameEditErrors.tooLong: true}
    : null;

final _whitespace = RegExp(r'\s');

/// An absolute `http` or `https` URL with a host, and no whitespace inside
/// it: spaces round it are trimmed before it is sent.
Map<String, Object?>? _webAddress(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final uri = _whitespace.hasMatch(trimmed) ? null : Uri.tryParse(trimmed);
  final valid =
      uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
  return valid ? null : const {GameEditErrors.webAddress: true};
}

/// Sets [GameEditErrors.notBelowMin] on the control [maxName] while it holds
/// an integer below [minName]'s, and clears it otherwise, leaving the
/// control's own errors as they are. Any integer counts, 0 and negatives
/// included, as the server compares any stored pair; a side that is empty or
/// isn't an integer is skipped. See [buildGameEditForm].
///
/// A check on the group, not on the maximum: it runs whenever either side
/// moves, and when the group is made, where the maximum's own check would run
/// before it has a group to read the minimum from.
Validator<dynamic> _notBelowMin(String minName, String maxName) =>
    Validators.delegate((group) {
      if (group is! FormGroup) return null;
      final max = group.control(maxName);
      final low = _integerOf(group.control(minName).value as String?);
      final high = _integerOf(max.value as String?);
      const key = GameEditErrors.notBelowMin;
      if (low != null && high != null && high < low) {
        final current = max.errors[key];
        if (current is! Map || current['min'] != low) {
          max.setErrors({
            ...max.errors,
            key: {'min': low},
          }, markAsDirty: false);
        }
      } else if (max.hasError(key)) {
        max.removeError(key);
      }
      return null;
    });
