/// Another tab has the server database open, in a way that keeps this tab
/// out (#686, #1111).
///
/// Thrown by `WebStorageInstaller.install` when another tab held the database
/// against this one for the whole wait: any other tab, when this tab is on
/// `unsafeIndexedDb`; any tab on IndexedDB, when this tab would move the
/// database to OPFS; and a tab that is moving it, when this one opens on
/// IndexedDB. This tab closed its connection, if it had one, without reading
/// or writing anything. Once the other tab closes, opening again reads what it
/// wrote.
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
