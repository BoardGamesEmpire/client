import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

/// The names of the plugins the [wanted] DataGateways come from, by plugin id
/// (#962).
///
/// Read when a plugin is first wanted, so a screen with no plugin's
/// DataGateway asks nothing, and again once the caller's access changes, as
/// the shell's [read] answers with no names while the caller can't list
/// plugins, which may only be until the access answer is in. A read that
/// fails leaves the names as they were.
class PluginNames extends StatefulWidget {
  const PluginNames({
    required this.wanted,
    required this.builder,
    this.read,
    this.access,
    super.key,
  });

  /// Reads the plugins' names, or null where there are none to read.
  final Future<Map<String, String>> Function()? read;

  /// The session's access, or null for a composition without one.
  final CallerAccessRepository? access;

  /// The plugins the screen names now.
  final Set<String> wanted;

  final Widget Function(BuildContext context, Map<String, String> names)
  builder;

  @override
  State<PluginNames> createState() => _PluginNamesState();
}

class _PluginNamesState extends State<PluginNames> {
  final BgeLogger _logger = BgeLogger('bge.data_gateway.plugin_names');
  Map<String, String> _names = const {};

  /// The plugins a read has been asked for since access last changed.
  final Set<String> _asked = {};

  /// Which read is the latest. An older one that answers late is dropped.
  int _reads = 0;

  StreamSubscription<CallerAccess>? _accessChanges;

  @override
  void initState() {
    super.initState();
    _accessChanges = widget.access?.changes.listen((_) {
      _asked.clear();
      _readWanted();
    });
    _readWanted();
  }

  @override
  void didUpdateWidget(PluginNames oldWidget) {
    super.didUpdateWidget(oldWidget);
    _readWanted();
  }

  void _readWanted() {
    final read = widget.read;
    if (read == null || widget.wanted.every(_asked.contains)) return;
    _asked.addAll(widget.wanted);
    unawaited(_read(read));
  }

  Future<void> _read(Future<Map<String, String>> Function() read) async {
    final mine = ++_reads;
    try {
      final names = await read();
      if (mounted && mine == _reads) setState(() => _names = names);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Plugin names read failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  void dispose() {
    unawaited(_accessChanges?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _names);
}
