import 'dart:typed_data';

/// Asks the user for a plugin artifact on their device (#236).
///
/// One implementation per platform family. Neither filters by file type: the
/// server says when a file is not a plugin.
abstract interface class PluginArtifactPicker {
  /// The file the user chose, or null when they closed the picker without
  /// choosing one.
  ///
  /// Throws a [PluginArtifactUnreadableException] when the chosen file's
  /// length can't be found out.
  Future<PickedPluginArtifact?> pick();
}

/// A plugin artifact the user chose. Whoever picked it owns it, and calls
/// [release] once done.
abstract interface class PickedPluginArtifact {
  /// The file's name, extension included.
  String get name;

  /// The file's length in bytes when it was picked.
  int get length;

  /// Reads the file. Every call starts a new read from the first byte, since a
  /// file is read again each time it is sent.
  ///
  /// Throws a [StateError] once the file is released.
  Stream<Uint8List> open();

  /// Gives up whatever the platform kept to read the file from. Safe to call
  /// more than once. The file can't be opened afterwards.
  Future<void> release();
}

/// A chosen plugin artifact can't be read: it is gone, it has changed since it
/// was picked, or the platform refused.
final class PluginArtifactUnreadableException implements Exception {
  const PluginArtifactUnreadableException(this.message, {this.cause});

  final String message;

  /// The underlying error, when there was one.
  final Object? cause;

  @override
  String toString() => 'PluginArtifactUnreadableException(message: $message)';
}
