import 'package:events/src/bloc/event_chat_bloc.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Takes the dialog or pop-up around [child] away once [isOver], as when the
/// chat closes: people's names and words must not outlast it (#1128).
///
/// It answers as one that was dismissed does.
class ChatModalGuard extends StatefulWidget {
  const ChatModalGuard({
    required this.bloc,
    required this.isOver,
    required this.child,
    super.key,
  });

  final EventChatBloc bloc;
  final bool Function(EventChatState state) isOver;
  final Widget child;

  @override
  State<ChatModalGuard> createState() => _ChatModalGuardState();
}

class _ChatModalGuardState extends State<ChatModalGuard> {
  @override
  void initState() {
    super.initState();
    // Over since it was asked for.
    _onState(widget.bloc.state);
  }

  /// [NavigatorState.removeRoute] can't run while a navigator is updating its
  /// history, so it waits for the frame.
  void _onState(EventChatState state) {
    if (!widget.isOver(state)) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          route.navigator!.removeRoute(route);
        }
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<EventChatBloc, EventChatState>(
        bloc: widget.bloc,
        listener: (context, state) => _onState(state),
        child: widget.child,
      );
}
