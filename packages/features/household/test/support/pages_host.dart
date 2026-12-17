import 'package:flutter/material.dart';

/// A list in a navigator whose pages are named as it builds, as a router
/// names them. The detail leaves with [PagesHostState.leave] as `go` and a
/// browser's Back take it away: by a build without it, not by a pop.
class PagesHost extends StatefulWidget {
  const PagesHost({required this.list, required this.detail, super.key});

  /// Builds the list, whose rows call the function they are given to open
  /// the detail.
  final Widget Function(VoidCallback open) list;

  final Widget detail;

  @override
  State<PagesHost> createState() => PagesHostState();
}

class PagesHostState extends State<PagesHost> {
  bool _open = false;

  void leave() => setState(() => _open = false);

  @override
  Widget build(BuildContext context) => Navigator(
    onDidRemovePage: (_) {},
    pages: [
      MaterialPage<void>(
        key: const ValueKey('list'),
        child: widget.list(() => setState(() => _open = true)),
      ),
      if (_open)
        MaterialPage<void>(key: const ValueKey('detail'), child: widget.detail),
    ],
  );
}
