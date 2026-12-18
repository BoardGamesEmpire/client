import 'package:interfaces/src/orchestration/active_server_scope.dart';
import 'package:interfaces/src/portability/user_data_export.dart';

/// A single exportable category of the current user's data (GDPR
/// Article 20 — right to data portability, #11).
///
/// One exporter per data category, written by the feature package that
/// owns the data (the collection feature's `GameCollectionExporter`,
/// #48). Each composition root (the native and the web root module)
/// passes its exporters to `registerUserDataExport`, which puts them in
/// the `UserDataExportRegistry`; the bundled output is assembled by
/// `UserDataExportBundler`.
///
/// ## Payload convention
///
/// - The payload is ALWAYS a JSON **object** envelope. Collections nest
///   inside a field (e.g. `{"entries": [...]}`) — never a bare
///   top-level list. This keeps every category forward-extensible
///   without a breaking bundle-schema change.
/// - Exporters emit the user's *data*, not client bookkeeping: pure
///   sync-state fields (`isDirty`, `isLocalOnly`) are stripped, and
///   tombstoned (soft-deleted) rows are excluded, mirroring read-path
///   semantics — a removed entry is not owned.
/// - Credentials (session tokens, password material) are NEVER
///   exported. Those are credentials, not user data.
///
/// ## Offline
///
/// An export must work offline. Exporters read the local cache. One whose
/// data isn't cached, as the user's profile is not (#91), may read the
/// server, for a bounded time. When that read fails it exports what it has,
/// says in its payload what is left out, and reports
/// [UserDataExportGap.partlyMissing].
///
/// Returning `null` means the category doesn't exist on this server and
/// omits it from the bundle entirely; an empty category still exports, as
/// an empty payload. An exporter that needs the session reads it with
/// `readExportSession`, which ends the export when there is none.
abstract interface class UserDataExporter {
  /// Stable identifier used as this category's key under the bundle's
  /// top-level `categories` object. camelCase, no spaces — e.g.
  /// `"gameCollection"`, `"households"`, `"profile"`.
  String get key;

  /// l10n key for this category's human-readable title, resolved by the
  /// export-confirmation UI (#93) against the owning feature's ARB.
  ///
  /// Interfaces stay locale-agnostic: never a literal display string.
  /// Labels co-locate with the exporter that owns the category.
  String get categoryNameKey;

  /// l10n key for this category's human-readable description, resolved
  /// by the export-confirmation UI (#93) against the owning feature's
  /// ARB.
  String get descriptionKey;

  /// Produces the JSON-object representation of the current user's data
  /// for this category, scoped to [server] (per-server: each server's
  /// admin is the data controller for that server's data).
  ///
  /// [refresh] asks the exporter to bring its cache up to date before it
  /// reads. The result's [UserDataExport.gap] says why the data may lack
  /// something the server holds, and is null when the server confirmed it.
  /// An exporter may wait on the network either way, but only for a bounded
  /// time: past that it answers with what it has, and the gap. Other
  /// exporters run at the same time, so it must not depend on their order.
  ///
  /// Returns `null` when the category doesn't exist on this server (an
  /// empty category still exports, as an empty payload).
  ///
  /// Errors propagate to the caller: a GDPR export must be complete or
  /// fail legibly — silently omitting a category is a correctness
  /// hazard.
  Future<UserDataExport?> export(ActiveServer server, {bool refresh = false});
}
