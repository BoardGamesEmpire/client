import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

void main() {
  late FocusNode node;

  setUp(() => node = FocusNode(debugLabel: 'control'));
  tearDown(() => node.dispose());

  Future<void> pump(WidgetTester tester, {required bool built}) =>
      tester.pumpWidget(
        MaterialApp(
          home: built
              ? Focus(focusNode: node, child: const SizedBox())
              : const SizedBox(),
        ),
      );

  test('null is neither built nor able to take focus', () {
    expect(nodeIsBuilt(null), isFalse);
    expect(nodeTakesFocus(null), isFalse);
  });

  testWidgets('a node no widget has had yet is neither', (tester) async {
    await pump(tester, built: false);

    expect(nodeIsBuilt(node), isFalse);
    expect(nodeTakesFocus(node), isFalse);
  });

  testWidgets('a built node that can take focus is both', (tester) async {
    await pump(tester, built: true);

    expect(nodeIsBuilt(node), isTrue);
    expect(nodeTakesFocus(node), isTrue);
  });

  testWidgets('a built node that cannot take focus is built only', (
    tester,
  ) async {
    node.canRequestFocus = false;
    await pump(tester, built: true);

    expect(nodeIsBuilt(node), isTrue);
    expect(nodeTakesFocus(node), isFalse);
  });

  testWidgets('a node whose widget has left is neither', (tester) async {
    await pump(tester, built: true);
    await pump(tester, built: false);

    // What makes the check needed: the node says it could take focus still.
    expect(node.context, isNotNull);
    expect(node.canRequestFocus, isTrue);
    expect(nodeIsBuilt(node), isFalse);
    expect(nodeTakesFocus(node), isFalse);
  });
}
