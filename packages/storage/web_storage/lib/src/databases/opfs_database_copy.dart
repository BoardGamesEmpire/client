import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Where drift keeps a database in OPFS: `drift_db/<name>/`, holding the
/// SQLite file as `database`.
const String _driftDirectory = 'drift_db';
const String _databaseFile = 'database';

/// The size in bytes of the `database` file of [databaseName]'s copy in OPFS,
/// or null when there is no such copy (#1111).
///
/// Drift's move from IndexedDB creates that file before it writes it, and a
/// write only lands when it is closed, so a move that fails, or a tab that
/// goes mid-copy, leaves a zero-byte file. Drift's own listing counts it as an
/// existing database, and the next open takes it for the database. The size
/// is how a leftover tells from a copy that holds data.
///
/// Only a missing folder or file means there is no copy. Any other error
/// propagates: a database that couldn't be read is not one that isn't there.
/// Another tab having the database open is no such error: the size reads while
/// its worker holds the file (measured in Chrome and Firefox).
Future<int?> opfsDatabaseSize(String databaseName) async =>
    (await _databaseFileOf(databaseName))?.size;

/// What tells one state of a database's copy in OPFS from another: the size of
/// its `database` file, and when it was last written, in milliseconds since
/// the epoch (#1111).
typedef OpfsDatabaseStamp = ({int size, int lastModified});

/// The stamp of [databaseName]'s copy in OPFS, or null when there is no copy
/// with data in it: a zero-byte file is a leftover, as [opfsDatabaseSize]
/// says. Throws as that does.
Future<OpfsDatabaseStamp?> opfsDatabaseStamp(String databaseName) async {
  final file = await _databaseFileOf(databaseName);
  if (file == null || file.size == 0) return null;
  return (size: file.size, lastModified: file.lastModified);
}

Future<web.File?> _databaseFileOf(String databaseName) async {
  final root = await _driftRoot();
  if (root == null) return null;
  final directory = await _orNotFound(
    () => root.getDirectoryHandle(databaseName).toDart,
  );
  if (directory == null) return null;
  final handle = await _orNotFound(
    () => directory.getFileHandle(_databaseFile).toDart,
  );
  if (handle == null) return null;
  return _orNotFound(() => handle.getFile().toDart);
}

/// Removes [databaseName]'s copy in OPFS, files and folder. Does nothing
/// where there is none.
Future<void> removeOpfsDatabase(String databaseName) async {
  final root = await _driftRoot();
  if (root == null) return;
  await _orNotFound(
    () => root
        .removeEntry(
          databaseName,
          web.FileSystemRemoveOptions(recursive: true),
        )
        .toDart,
  );
}

/// Whether this browser context has OPFS at all. It needs a secure context, so
/// a page on plain HTTP has none, and nor does an older browser.
bool get hasOpfs {
  final navigator = web.window.navigator;
  return navigator.has('storage') && navigator.storage.has('getDirectory');
}

/// The folder drift keeps its OPFS databases in, or null when this context has
/// no OPFS or no database was ever stored there.
Future<web.FileSystemDirectoryHandle?> _driftRoot() async {
  if (!hasOpfs) return null;
  final root = await web.window.navigator.storage.getDirectory().toDart;
  return _orNotFound(() => root.getDirectoryHandle(_driftDirectory).toDart);
}

/// Runs [request], answering null when the thing it asks for isn't there.
Future<T?> _orNotFound<T>(Future<T> Function() request) async {
  try {
    return await request();
  } on Object catch (error) {
    if (error.isA<web.DOMException>() &&
        (error as web.DOMException).name == 'NotFoundError') {
      return null;
    }
    rethrow;
  }
}
