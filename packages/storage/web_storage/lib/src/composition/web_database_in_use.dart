/// Another tab has the server database open, in a way that keeps this tab
/// out (#686, #1111).
///
/// Thrown by `WebStorageInstaller.install` when the database landed on
/// IndexedDB and another tab held it against this one for the whole wait: on
/// `unsafeIndexedDb`, any other tab; on `sharedIndexedDb`, a tab that holds it
/// exclusively. This tab closed its connection without reading or writing
/// anything. Once the other tab closes, opening again reads what it wrote.
///
/// Typed so the app layer can show the in-use screen, and not count it as a
/// database that won't open.
final class WebDatabaseInUse implements Exception {
  /// Names the database another tab holds.
  const WebDatabaseInUse(this.databaseName);

  /// The storage name of the database, from
  /// `WebWasmExecutorFactory.databaseName`.
  final String databaseName;

  @override
  String toString() => 'WebDatabaseInUse: $databaseName is open in another tab';
}
