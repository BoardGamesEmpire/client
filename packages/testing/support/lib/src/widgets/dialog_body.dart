import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scrolls the open dialog to its end and expects its [body] whole: laid out
/// at the full height its text needs, with its end inside the scroll view and
/// every one of [buttons] inside [window] (#1399). A body that is cut throws
/// nothing, so this is the only check that sees it.
Future<void> expectWholeDialogBody(
  WidgetTester tester, {
  required Finder body,
  required List<Finder> buttons,
  required Size window,
}) async {
  expect(tester.takeException(), isNull);
  final text = tester.renderObject<RenderBox>(body);
  expect(text.size.height, text.getMaxIntrinsicHeight(text.size.width));

  final scrollView = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(SingleChildScrollView),
  );
  await tester.drag(scrollView, const Offset(0, -5000));
  await tester.pumpAndSettle();
  expect(
    tester.getRect(body).bottom,
    lessThanOrEqualTo(tester.getRect(scrollView).bottom),
  );
  for (final button in buttons) {
    final rect = tester.getRect(button);
    expect((Offset.zero & window).expandToInclude(rect), Offset.zero & window);
  }
}
