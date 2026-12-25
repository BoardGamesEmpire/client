import 'package:app_shell/src/widgets/once_found.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pins how a page built before its session is live finds what it needs
/// (#1477).
void main() {
  late ValueNotifier<int> sessionLive;
  late int asked;
  String? there;

  setUp(() {
    sessionLive = ValueNotifier(0);
    addTearDown(sessionLive.dispose);
    asked = 0;
    there = null;
  });

  Widget page() => Directionality(
    textDirection: TextDirection.ltr,
    child: OnceFound<String>(
      find: () {
        asked++;
        return there;
      },
      sessionLive: sessionLive,
      builder: (_, found) => Text(found ?? 'nothing yet'),
    ),
  );

  testWidgets('what is there already shows at once, and is not asked for '
      'again', (tester) async {
    there = 'first';
    await tester.pumpWidget(page());
    expect(find.text('first'), findsOneWidget);

    there = 'second';
    sessionLive.value++;
    await tester.pumpWidget(page());

    expect(find.text('first'), findsOneWidget);
    expect(asked, 1);
  });

  testWidgets('what is not there is looked for each time the session moves, '
      'and then kept', (tester) async {
    await tester.pumpWidget(page());
    sessionLive.value++;
    await tester.pump();
    expect(find.text('nothing yet'), findsOneWidget);

    there = 'late';
    sessionLive.value++;
    await tester.pump();
    expect(find.text('late'), findsOneWidget);

    there = null;
    sessionLive.value++;
    await tester.pump();
    expect(find.text('late'), findsOneWidget);
    expect(asked, 3);
  });

  testWidgets('a page that has gone looks no more', (tester) async {
    await tester.pumpWidget(page());
    await tester.pumpWidget(const SizedBox());

    sessionLive.value++;
    expect(asked, 1);
  });
}
