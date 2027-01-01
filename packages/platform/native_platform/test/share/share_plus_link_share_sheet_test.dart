import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/services.dart';
import 'package:native_platform/src/share/share_plus_link_share_sheet.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  final web = Uri.parse('https://bge.example/server/srv-1/event/e-1');
  final app = Uri.parse(
    'bge://server/srv-1/event/e-1?address=https%3A%2F%2Fbge.example',
  );

  late List<ShareParams> asked;

  SharePlusLinkShareSheet sheetThatAnswers(ShareResultStatus status) {
    asked = [];
    return SharePlusLinkShareSheet(
      share: (params) async {
        asked.add(params);
        return ShareResult('raw', status);
      },
    );
  }

  test('an https link is shared as a link', () async {
    final sheet = sheetThatAnswers(ShareResultStatus.success);

    await sheet.share(web);

    expect(asked.single.uri, web);
    expect(asked.single.text, isNull);
  });

  test('an http link is shared as a link too', () async {
    final sheet = sheetThatAnswers(ShareResultStatus.success);
    final local = Uri.parse('http://localhost:3000/server/srv-1/game/g-1');

    await sheet.share(local);

    expect(asked.single.uri, local);
    expect(asked.single.text, isNull);
  });

  // An app that takes a link may turn down one that isn't a web address, or
  // show nothing for it. As text it goes through whole.
  test('a bge link is shared as text', () async {
    final sheet = sheetThatAnswers(ShareResultStatus.success);

    await sheet.share(app);

    expect(asked.single.uri, isNull);
    expect(asked.single.text, app.toString());
  });

  test('the sheet is pointed at the anchor', () async {
    final sheet = sheetThatAnswers(ShareResultStatus.success);
    const anchor = (left: 30.0, top: 40.0, width: 50.0, height: 60.0);

    await sheet.share(web, anchor: anchor);
    await sheet.share(app, anchor: anchor);

    const rect = Rect.fromLTWH(30, 40, 50, 60);
    expect(asked.map((params) => params.sharePositionOrigin), [rect, rect]);
  });

  test('no anchor, or one with no size, points the sheet at nothing', () async {
    final sheet = sheetThatAnswers(ShareResultStatus.success);

    await sheet.share(web);
    await sheet.share(
      web,
      anchor: (left: 30.0, top: 40.0, width: 0.0, height: 60.0),
    );

    expect(asked.map((params) => params.sharePositionOrigin), [null, null]);
  });

  test('says how the sheet was left', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    expect(
      await sheetThatAnswers(ShareResultStatus.success).share(web),
      LinkShareOutcome.shared,
    );
    expect(
      await sheetThatAnswers(ShareResultStatus.dismissed).share(web),
      LinkShareOutcome.dismissed,
    );
    expect(
      await sheetThatAnswers(ShareResultStatus.unavailable).share(web),
      LinkShareOutcome.unknown,
    );
  });

  // Android's own Copy button closes the sheet without naming an app, and
  // the plugin calls that dismissed. The link may well have been taken.
  test("on Android, a dismissed sheet doesn't say whether the link went "
      'out', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    expect(
      await sheetThatAnswers(ShareResultStatus.dismissed).share(web),
      LinkShareOutcome.unknown,
    );
    expect(
      await sheetThatAnswers(ShareResultStatus.success).share(web),
      LinkShareOutcome.shared,
    );
  });

  test('a sheet that cannot open throws', () async {
    final sheet = SharePlusLinkShareSheet(
      share: (_) async => throw StateError('no sheet'),
    );

    await expectLater(sheet.share(web), throwsStateError);
  });
}
