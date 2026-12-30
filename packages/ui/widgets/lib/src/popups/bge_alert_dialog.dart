import 'package:flutter/material.dart';
import 'package:ui/src/layout/bge_heading.dart';
import 'package:ui/src/layout/fill_on_phones.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The alert every dialog in the app is (#646, #1399): a [title], its
/// [content] and the [actions] that close it. Return one from
/// `showBgeDialog`'s builder.
///
/// It is Flutter's [AlertDialog] with what each dialog would otherwise have
/// to remember:
///
/// - **It always scrolls.** Without that, a body that doesn't fit is cut with
///   no error, as happens on a small phone at 200% text (#1399).
/// - **[title] names the dialog's route too**, as `showBgeDialog` asks, and is
///   a level-1 heading (#1101).
/// - **On a phone the actions stack**, each at the dialog's full width, in
///   the order they have in the row: Cancel first and on top, the confirming
///   action last. So reading and Tab order don't change with the window, and
///   a destructive action isn't reached first. In a wider window they are a
///   row at the end edge, for as long as they fit in one.
/// - **On a phone it stands 16dp from the window's sides**, not Flutter's
///   40dp, so that a title's words stay whole at 320dp and 200% text. While a
///   keyboard is up it may take the whole height above it, since on a phone on
///   its side the stacked actions would otherwise leave a field no room.
///
/// A phone is the [BgeWindowClass.compact] window. The tree is the same in
/// every window, so an action keeps its state and its focus when the window
/// is resized or turned while the dialog is open.
class BgeAlertDialog extends StatelessWidget {
  /// Creates an alert that shows [title] over [content] and [actions].
  const BgeAlertDialog({
    required this.title,
    required this.content,
    required this.actions,
    super.key,
  });

  /// The dialog's title, and its name for a screen reader. The same string as
  /// `showBgeDialog`'s `semanticLabel`.
  final String title;

  /// What the dialog says or asks for. It scrolls with the title.
  final Widget content;

  /// The buttons, Cancel first and the confirming action last.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final phone = BgeWindowClass.of(context) == BgeWindowClass.compact;
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    return AlertDialog(
      scrollable: true,
      semanticLabel: title,
      insetPadding: phone
          ? EdgeInsets.symmetric(
              horizontal: tokens.spaceMd,
              vertical: keyboardUp ? 0 : tokens.spaceLg,
            )
          : null,
      title: BgeHeading(
        title,
        headingLevel: 1,
        // As [AlertDialog] finds it, since the heading would otherwise take
        // its own default.
        style:
            DialogTheme.of(context).titleTextStyle ??
            Theme.of(context).textTheme.headlineSmall,
      ),
      content: content,
      actions: [for (final action in actions) FillOnPhones(child: action)],
    );
  }
}
