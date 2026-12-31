import 'dart:async';

import 'package:events/src/chat/chat_status_line.dart';
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';

/// Says that someone is now muted (#1128), aloud once: a live region is read
/// again each time a dialog over the page closes, and this one stays until it
/// is dismissed.
class ChatMutedBanner extends StatefulWidget {
  const ChatMutedBanner({
    required this.message,
    required this.action,
    super.key,
  });

  final String message;
  final Widget action;

  @override
  State<ChatMutedBanner> createState() => _ChatMutedBannerState();
}

class _ChatMutedBannerState extends State<ChatMutedBanner> {
  late final Timer _said;
  bool _announce = true;

  @override
  void initState() {
    super.initState();
    _said = Timer(
      ChatAnnouncer.stay,
      () => setState(() => _announce = false),
    );
  }

  @override
  void dispose() {
    _said.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BgeInlineBanner(
    tone: BgeBannerTone.success,
    message: widget.message,
    action: widget.action,
    // The field is under it.
    stackOnPhones: false,
    announce: _announce,
  );
}
