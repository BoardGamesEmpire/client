/// Why a category's data is not all the server holds now (#91).
enum UserDataExportGap {
  /// The data is this device's copy and the server hasn't confirmed it is
  /// current: no recent pass reached the server, so changes made elsewhere
  /// may be missing.
  maybeOutdated,

  /// Part of the category could not be read, and is not in the data.
  partlyMissing,
}

/// One category's exported data (#48).
final class UserDataExport {
  const UserDataExport(this.data, {this.gap});

  /// The JSON-object payload placed under the exporter's key.
  final Map<String, Object?> data;

  /// Why [data] may lack something the server holds, or null when the server
  /// confirmed it.
  ///
  /// About what may be missing, not what is added. Changes made on this
  /// device and not yet synced are the user's data, are in [data], and
  /// are no gap. Nor is a value this build doesn't know, such as a setting a
  /// newer server added: it is an explicit `null` in [data], and asking the
  /// server again wouldn't change it.
  ///
  /// How recent a confirmation has to be is the exporter's to decide, and
  /// its class doc says.
  final UserDataExportGap? gap;

  /// Whether the server confirmed [data]: it has no [gap].
  bool get confirmed => gap == null;
}
