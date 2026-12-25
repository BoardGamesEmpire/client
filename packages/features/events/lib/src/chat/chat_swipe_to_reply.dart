import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Answers a message by dragging it towards the end edge and letting go
/// (#1437), by finger or pen.
///
/// Not by mouse: its drag selects the message's text. The message's menu has
/// the same reply, for a mouse, a keyboard and a screen reader, so this is out
/// of the semantics tree.
class ChatSwipeToReply extends StatefulWidget {
  const ChatSwipeToReply({
    required this.onReply,
    required this.child,
    super.key,
  });

  /// How far [child] has to be dragged, and as far as it goes.
  static const double threshold = 64;

  static const Duration _back = Duration(milliseconds: 150);

  /// Null while there is nothing to answer: [child] can't be dragged then.
  final VoidCallback? onReply;
  final Widget child;

  @override
  State<ChatSwipeToReply> createState() => _ChatSwipeToReplyState();
}

class _ChatSwipeToReplyState extends State<ChatSwipeToReply>
    with SingleTickerProviderStateMixin {
  /// How far [ChatSwipeToReply.child] is out, of the whole way.
  late final AnimationController _out = AnimationController(vsync: this);

  /// How far the pointer has gone towards the end edge since it went down.
  double _dragged = 0;

  /// Whether this drag has said that letting go would reply.
  bool _told = false;

  /// Whether the pointer was lifted. A drag also ends where the system takes
  /// the pointer, or a pen's button is pressed, and neither is letting go.
  bool _lifted = false;

  bool get _isFar => _dragged >= ChatSwipeToReply.threshold;

  @override
  void didUpdateWidget(ChatSwipeToReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The recognizer goes, and a drag it was in ends without a word.
    if (widget.onReply == null && oldWidget.onReply != null) _out.value = 0;
  }

  @override
  void dispose() {
    _out.dispose();
    super.dispose();
  }

  void _onStart(DragStartDetails details) {
    _dragged = 0;
    _told = false;
    _lifted = false;
  }

  void _onUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta!;
    _dragged += switch (Directionality.of(context)) {
      TextDirection.ltr => delta,
      TextDirection.rtl => -delta,
    };
    _out.value = _dragged / ChatSwipeToReply.threshold;
    if (_isFar && !_told) {
      _told = true;
      unawaited(HapticFeedback.lightImpact());
    }
  }

  void _onEnd(DragEndDetails details) {
    _out.animateBack(
      0,
      duration: BgeMotion.durationOf(context, ChatSwipeToReply._back),
      curve: BgeMotion.standard,
    );
    if (_isFar && _lifted) widget.onReply?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final sign = switch (Directionality.of(context)) {
      TextDirection.ltr => 1,
      TextDirection.rtl => -1,
    };
    return Listener(
      behavior: HitTestBehavior.translucent,
      // Each is heard before the drag's end.
      onPointerUp: (_) => _lifted = true,
      onPointerCancel: (_) => _lifted = false,
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        gestures: {
          if (widget.onReply != null)
            HorizontalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  HorizontalDragGestureRecognizer
                >(
                  () => HorizontalDragGestureRecognizer(
                    debugOwner: this,
                    supportedDevices: const {
                      PointerDeviceKind.touch,
                      PointerDeviceKind.stylus,
                      PointerDeviceKind.invertedStylus,
                    },
                  ),
                  (recognizer) => recognizer
                    // The way it took to tell this from a tap counts.
                    ..dragStartBehavior = DragStartBehavior.down
                    ..onStart = _onStart
                    ..onUpdate = _onUpdate
                    // No onCancel: it is only of a drag that never started.
                    ..onEnd = _onEnd,
                ),
        },
        child: Stack(
          children: [
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              child: FadeTransition(
                opacity: _out,
                child: ExcludeSemantics(
                  child: Icon(
                    Icons.reply,
                    size: tokens.spaceLg,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            AnimatedBuilder(
              animation: _out,
              builder: (context, child) => Transform.translate(
                offset: Offset(
                  sign * _out.value * ChatSwipeToReply.threshold,
                  0,
                ),
                child: child,
              ),
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}
