import 'package:drift/drift.dart';

/// What the server was last known to hold of each user's home layout, and how
/// the device's copy in `home_layouts` stands against it (#1371): one row per
/// user, and no row until something was read, saved or sent.
///
/// In the server's database, keyed per user as `home_layouts` is. Each layout
/// is a JSON array of entries as that table keeps them.
///
/// - **No layout and no entries.** [serverVersion] says whether the server
///   holds a layout. [serverEntries] can be null beside it: the server's holds
///   no entry this app accepts, and the next change still has to name its
///   version.
/// - **No foreign key.** [userId] is a server-assigned id with no users table
///   behind it.
class HomeLayoutSyncTable extends Table {
  TextColumn get userId => text()();

  /// The user's own layout, as the server last gave it.
  TextColumn get serverEntries => text().nullable()();

  /// Its version, or null when the server has none or was never heard.
  IntColumn get serverVersion => integer().nullable()();

  /// The server's default, as last read.
  TextColumn get defaultEntries => text().nullable()();

  /// Its version, or null when the server has none or was never read.
  IntColumn get defaultVersion => integer().nullable()();

  /// A JSON array of the layouts sent with no answer yet, oldest first, each
  /// null for "use the default". Any of them may be what the server holds.
  TextColumn get unanswered => text().nullable()();

  /// Whether a read of the server has ever landed.
  BoolColumn get everRead => boolean().withDefault(const Constant(false))();

  /// Goes up with each change to what is known of the user's own layout. A
  /// read that started at another value of it is out of date.
  IntColumn get revision => integer().withDefault(const Constant(0))();

  /// `HomeLayouts.adoption`.
  IntColumn get adoption => integer().withDefault(const Constant(0))();

  /// `HomeLayouts.dropped`.
  IntColumn get dropped => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {userId};

  @override
  String get tableName => 'home_layout_sync';
}
