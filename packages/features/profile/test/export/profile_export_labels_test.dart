import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:profile/profile.dart';

void main() {
  const expected = (
    name: 'Profile',
    description:
        'Your account details and your profile, including any dietary '
        "restrictions and accessibility needs you've added.",
  );

  Future<BuildContext> pumpContext(WidgetTester tester) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [ProfileLocalizations.delegate],
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    return captured;
  }

  testWidgets('both keys resolve to the same name and description', (
    tester,
  ) async {
    final context = await pumpContext(tester);

    expect(profileExportLabels(context, 'profileExportName'), expected);
    expect(profileExportLabels(context, 'profileExportDescription'), expected);
  });

  testWidgets('an unknown key resolves to null', (tester) async {
    final context = await pumpContext(tester);

    expect(profileExportLabels(context, 'unknown'), isNull);
  });
}
