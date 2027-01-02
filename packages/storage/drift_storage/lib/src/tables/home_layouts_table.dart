import 'package:drift/drift.dart';

/// The Home layout each user customized (#1369): one row per user, and no row
/// for a user who follows the default.
///
/// In the server's database, keyed per user like `list_layouts` (#710), so a
/// shared device keeps each user's layout apart and wiping the server's data
/// wipes it too. The server keeps the user's layout, and this copy is what
/// Home reads, changes not sent yet included. `home_layout_sync` holds the
/// server's side (#1371).
///
/// - **One JSON array.** [entries] holds objects with an `id` string, a
///   `hidden` bool and an optional `settings` of any JSON value, in Home's
///   order. An entry's `settings` is stored as the JSON value it encodes,
///   nested, not as an escaped string, as the server takes it. The reader
///   drops what it can't make sense of rather than guessing.
/// - **No foreign key.** [userId] is a server-assigned id with no users
///   table behind it.
class HomeLayoutsTable extends Table {
  TextColumn get userId => text()();

  /// A JSON array of the layout's entries, in order.
  TextColumn get entries => text()();

  @override
  Set<Column> get primaryKey => {userId};

  @override
  String get tableName => 'home_layouts';
}
