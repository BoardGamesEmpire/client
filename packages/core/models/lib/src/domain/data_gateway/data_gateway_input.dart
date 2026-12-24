import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:models/src/domain/data_gateway/data_gateway.dart';

part 'data_gateway_input.freezed.dart';

/// The values the add and edit forms collect for a DataGateway (#41).
///
/// Already trimmed and validated by the form. There is no credentials field:
/// the client creates every DataGateway with the "None" auth type, because no
/// other type connects yet (#41).
@freezed
abstract class DataGatewayInput with _$DataGatewayInput {
  const factory DataGatewayInput({
    required String name,
    required String connectionUrl,
    required int connectionPort,

    /// Null when the field was left blank.
    String? description,
  }) = _DataGatewayInput;
}

/// The fields an edit changed, and nothing else (#41).
///
/// A null field was left as it was. An edit sends only these, so a field the
/// form did not touch cannot overwrite a change someone else made since the
/// row was read.
@freezed
abstract class DataGatewayChanges with _$DataGatewayChanges {
  const factory DataGatewayChanges({
    String? name,
    String? connectionUrl,
    int? connectionPort,

    /// The new description. An **empty string clears it**: null already
    /// means "unchanged", so emptying the field needs a value of its own.
    String? description,
  }) = _DataGatewayChanges;
  const DataGatewayChanges._();

  /// What [input] changes about [original].
  ///
  /// A blank description in the input against a set one in the original is a
  /// change to empty, which clears it.
  ///
  /// The original's text is compared trimmed, as the form reads its own. The
  /// server keeps a value as sent, so a row saved elsewhere can have spaces
  /// around one; compared as stored, a field the form left alone would read
  /// as changed and be sent.
  ///
  /// Throws [ArgumentError] for a plugin's row (#962). It has no address, and
  /// reading a missing one as empty would send a connection field the server
  /// refuses. Its edit changes only what [DataGatewayChanges.detailsBetween]
  /// does.
  factory DataGatewayChanges.between(
    DataGateway original,
    DataGatewayInput input,
  ) {
    if (original.isFromPlugin) {
      throw ArgumentError.value(
        original,
        'original',
        "a plugin's DataGateway has no connection fields to change",
      );
    }
    return DataGatewayChanges.detailsBetween(
      original,
      name: input.name,
      description: input.description ?? '',
    ).copyWith(
      connectionUrl: input.connectionUrl == original.connectionUrl?.trim()
          ? null
          : input.connectionUrl,
      connectionPort: input.connectionPort == original.connectionPort
          ? null
          : input.connectionPort,
    );
  }

  /// What a new [name] and [description] change about [original], and nothing
  /// about where it is (#962). An empty [description] is a blank one.
  ///
  /// Text is compared as [DataGatewayChanges.between] compares it.
  factory DataGatewayChanges.detailsBetween(
    DataGateway original, {
    required String name,
    required String description,
  }) => DataGatewayChanges(
    name: name == original.name.trim() ? null : name,
    description: description == (original.description?.trim() ?? '')
        ? null
        : description,
  );

  /// Whether [row] holds every value these changes set (#566).
  ///
  /// A null field isn't compared. Text is compared trimmed, as in
  /// [DataGatewayChanges.between], and an empty description matches a row
  /// with none. An address or port a row lacks matches no value set for it.
  bool heldBy(DataGateway row) =>
      (name == null || name == row.name.trim()) &&
      (connectionUrl == null || connectionUrl == row.connectionUrl?.trim()) &&
      (connectionPort == null || connectionPort == row.connectionPort) &&
      (description == null || description == (row.description?.trim() ?? ''));

  /// Whether nothing changed. The server refuses an empty update with a 400.
  bool get isEmpty =>
      name == null &&
      connectionUrl == null &&
      connectionPort == null &&
      description == null;
}
