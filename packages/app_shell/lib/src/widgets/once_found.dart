import 'package:flutter/widgets.dart';

/// Builds with what [find] answers, for a page whose route can be built while
/// the user's session is still being installed (#1477).
///
/// Nothing builds such a route again once the session is live. So this asks
/// [find] as it is first built, and while the answer is null, again each time
/// [sessionLive] moves. The first answer is kept, whatever happens to the
/// session after: what it holds was resolved while the session was live, and
/// asking again as the page leaves would find services on their way out.
class OnceFound<T extends Object> extends StatefulWidget {
  const OnceFound({
    required this.find,
    required this.sessionLive,
    required this.builder,
    super.key,
  });

  /// Looks for what the page needs. Null while it isn't there yet.
  final T? Function() find;

  /// Moves as a session goes live.
  final Listenable sessionLive;

  /// Builds the page, with null until there is an answer.
  final Widget Function(BuildContext context, T? found) builder;

  @override
  State<OnceFound<T>> createState() => _OnceFoundState<T>();
}

class _OnceFoundState<T extends Object> extends State<OnceFound<T>> {
  T? _found;

  /// What this listens to, while it still looks.
  Listenable? _listening;

  @override
  void initState() {
    super.initState();
    _found = widget.find();
    if (_found == null) {
      _listening = widget.sessionLive..addListener(_look);
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _look() {
    final found = widget.find();
    if (found == null) return;
    _stop();
    setState(() => _found = found);
  }

  void _stop() {
    _listening?.removeListener(_look);
    _listening = null;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _found);
}
