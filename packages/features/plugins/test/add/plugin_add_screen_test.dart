import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_artifacts.dart';

const _url = 'https://plugins.example.com/bgg.tgz';

void main() {
  late FakePluginArtifactRemote remote;
  late FakePluginArtifactPicker picker;
  late List<String> posted;

  setUp(() {
    remote = FakePluginArtifactRemote()
      ..onPost = (_, {onSendProgress, cancelled}) async => review();
    picker = FakePluginArtifactPicker(() async => FakePickedFile());
    posted = [];
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    bool hasPicker = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: PluginAddScreen(
          remote: remote,
          picker: hasPicker ? picker : null,
          onPosted: (_, sha256) => posted.add(sha256),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final link = find.byKey(PluginAddScreen.linkKey);
  final checksum = find.byKey(PluginAddScreen.checksumKey);
  final file = find.byKey(PluginAddScreen.fileKey);
  final submit = find.byKey(PluginAddScreen.submitKey);
  final cancel = find.byKey(PluginAddScreen.cancelKey);
  final check = find.byKey(PluginAddScreen.checkKey);

  Finder failure(String text) => find.descendant(
    of: find.byType(BgeInlineBanner),
    matching: find.textContaining(text),
  );

  /// Taps [target], and pumps a few frames rather than settling, since a bar
  /// or a spinner never does.
  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> enter(WidgetTester tester, Finder field, String text) async {
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pump();
  }

  Future<void> sendLink(
    WidgetTester tester, {
    String url = _url,
    String checksumText = sha,
  }) async {
    await enter(tester, link, url);
    await enter(tester, checksum, checksumText);
    await press(tester, submit);
  }

  Future<void> chooseFile(WidgetTester tester) async {
    await press(tester, find.text('File'));
    await press(tester, file);
  }

  Future<void> sendFile(WidgetTester tester) async {
    await chooseFile(tester);
    await enter(tester, checksum, sha);
    await press(tester, submit);
  }

  FocusNode focusOf(WidgetTester tester, Finder button) => Focus.of(
    tester.element(
      find.descendant(of: button, matching: find.byType(Text)).first,
    ),
  );

  /// Holds the post, and hands over its progress listener.
  (Completer<PluginArtifactReview>, void Function(int, int) Function())
  holdPost() {
    final post = Completer<PluginArtifactReview>();
    void Function(int, int)? report;
    remote.onPost = (_, {onSendProgress, cancelled}) {
      report = onSendProgress;
      unawaited(
        cancelled?.then((_) {
          if (!post.isCompleted) {
            post.completeError(const PluginPostCancelledException('stopped'));
          }
        }),
      );
      return post.future;
    };
    return (post, () => report!);
  }

  testWidgets('sends the link with the checksum, trimmed and in lower case', (
    tester,
  ) async {
    await pumpScreen(tester);

    await sendLink(
      tester,
      url: '  $_url ',
      checksumText: '  ${sha.toUpperCase()}\t',
    );

    expect(remote.calls, ['post($_url, $sha)']);
    expect(posted, [sha]);
  });

  testWidgets('sends the chosen file, and says its name and size', (
    tester,
  ) async {
    await pumpScreen(tester);

    await chooseFile(tester);
    expect(find.text('bgg.tgz, 2 KiB'), findsOneWidget);
    expect(find.text('Choose another'), findsOneWidget);

    await enter(tester, checksum, sha);
    await press(tester, submit);

    expect(remote.calls, ['post(bgg.tgz, $sha)']);
    expect(posted, [sha]);
  });

  testWidgets('offers only the link where there is no picker', (tester) async {
    await pumpScreen(tester, hasPicker: false);

    expect(find.byKey(PluginAddScreen.sourceKey), findsNothing);
    await sendLink(tester);
    expect(posted, [sha]);
  });

  for (final (name, url, error) in [
    ('empty', '  ', 'Enter a link.'),
    (
      'no web address',
      'ftp://example.com/a.tgz',
      'Enter a link that starts with http:// or https://.',
    ),
    (
      'without a host',
      'https://',
      'Enter a link that starts with http:// or https://.',
    ),
    (
      'too long',
      'https://example.com/${'a' * 2048}',
      'This link is too long. It can have at most 2048 characters.',
    ),
  ]) {
    testWidgets('refuses a link that is $name', (tester) async {
      await pumpScreen(tester);

      await sendLink(tester, url: url);

      expect(find.text(error), findsOneWidget);
      expect(remote.calls, isEmpty);
    });
  }

  for (final (text, error) in [
    ('', 'Enter the checksum.'),
    (
      'abc123',
      'A SHA-256 checksum is 64 characters, each 0 to 9 or A to F.',
    ),
    (
      '${sha.substring(1)}g',
      'A SHA-256 checksum is 64 characters, each 0 to 9 or A to F.',
    ),
  ]) {
    testWidgets('refuses the checksum "$text"', (tester) async {
      await pumpScreen(tester);

      await sendLink(tester, checksumText: text);

      expect(find.text(error), findsOneWidget);
      expect(remote.calls, isEmpty);
    });
  }

  testWidgets('a send without a file says so, on the file button', (
    tester,
  ) async {
    await pumpScreen(tester);
    await press(tester, find.text('File'));
    await enter(tester, checksum, sha);

    await press(tester, submit);

    expect(find.text('Choose a file first.'), findsOneWidget);
    expect(focusOf(tester, file).hasPrimaryFocus, isTrue);
    expect(remote.calls, isEmpty);
  });

  testWidgets('refuses a file over the limit, and keeps the earlier one', (
    tester,
  ) async {
    await pumpScreen(tester);
    await chooseFile(tester);
    final large = FakePickedFile(
      name: 'large.tgz',
      length: PluginArtifactRemoteDataSource.maxArtifactBytes + 1,
    );
    picker.onPick = () async => large;

    await press(tester, file);

    expect(
      find.text('This file is 100.1 MiB. A plugin can be at most 100 MiB.'),
      findsOneWidget,
    );
    expect(find.text('bgg.tgz, 2 KiB'), findsOneWidget);
    expect(large.releases, 1);
  });

  testWidgets('says how far an upload is, and announces only the start, half '
      'way and the check', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpScreen(tester);
    final (_, report) = holdPost();
    await sendFile(tester);
    Future<String> after(int sent, int total) async {
      report()(sent, total);
      await tester.pump();
      return tester
          .getSemantics(find.byKey(PluginAddScreen.milestoneKey))
          .label;
    }

    expect(await after(0, 100), 'Uploading, 0%');
    expect(await after(37, 100), 'Uploading, 0%');
    expect(find.text('Uploading, 37%'), findsOneWidget);
    expect(await after(50, 100), 'Uploading, 50%');
    expect(await after(99, 100), 'Uploading, 50%');
    expect(find.text('Uploading, 99%'), findsOneWidget);
    expect(await after(100, 100), 'Checking the plugin');
    expect(find.text('Checking the plugin'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("an upload that can't be measured shows no percentage", (
    tester,
  ) async {
    await pumpScreen(tester);
    final (_, report) = holdPost();
    await sendFile(tester);

    report()(0, 0);
    await tester.pump();

    expect(find.text('Uploading'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(PluginAddScreen.progressKey),
          )
          .value,
      isNull,
    );
  });

  testWidgets('a link says that it can take minutes, and holds the form', (
    tester,
  ) async {
    await pumpScreen(tester);
    final (post, _) = holdPost();
    await sendLink(tester);

    expect(
      find.text(
        'Downloading and checking the plugin. This can take several minutes.',
      ),
      findsOneWidget,
    );
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.readOnly, isTrue);
    }
    // A second press sends nothing.
    await tester.tap(submit, warnIfMissed: false);
    await tester.pump();
    expect(remote.calls, hasLength(1));

    post.complete(review());
    await tester.pump();
    await tester.pump();
    expect(posted, [sha]);
  });

  testWidgets('Cancel stops the upload, and gives the form and focus back', (
    tester,
  ) async {
    await pumpScreen(tester);
    holdPost();
    await sendFile(tester);
    focusOf(tester, cancel).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(cancel, findsNothing);
    expect(find.text('bgg.tgz, 2 KiB'), findsOneWidget);
    expect(find.byType(BgeInlineBanner), findsNothing);
    expect(focusOf(tester, submit).hasPrimaryFocus, isTrue);
    expect(posted, isEmpty);
  });

  testWidgets('a refusal keeps the file and the checksum, to send again', (
    tester,
  ) async {
    await pumpScreen(tester);
    remote.onPost = (_, {onSendProgress, cancelled}) async =>
        throw refused(PluginRefusalCode.uploadInvalid);
    await sendFile(tester);
    await tester.pumpAndSettle();

    expect(failure("The file didn't arrive whole."), findsOneWidget);
    expect(find.text('bgg.tgz, 2 KiB'), findsOneWidget);
    expect(find.text(sha), findsOneWidget);

    remote.onPost = (_, {onSendProgress, cancelled}) async => review();
    await press(tester, submit);
    expect(posted, [sha]);
  });

  testWidgets('an edit retires a refusal', (tester) async {
    await pumpScreen(tester);
    remote.onPost = (_, {onSendProgress, cancelled}) async =>
        throw refused(PluginRefusalCode.checksumMismatch);
    await sendLink(tester);
    await tester.pumpAndSettle();
    expect(failure("doesn't have this checksum"), findsOneWidget);

    await enter(tester, link, '${_url}2');
    await tester.pumpAndSettle();

    expect(find.byType(BgeInlineBanner), findsNothing);
  });

  group('with no answer', () {
    setUp(() {
      remote
        ..onPost = ((_, {onSendProgress, cancelled}) async =>
            throw const PluginTransientException('lost'))
        ..onFetch = (_) async =>
            throw refused(PluginRefusalCode.artifactNotFound);
    });

    testWidgets('offers Check again and Send again', (tester) async {
      await pumpScreen(tester);
      await sendLink(tester);
      await tester.pumpAndSettle();

      expect(
        failure(
          "The server didn't answer. If it's still working on the plugin, it "
          'can appear here in a few minutes.',
        ),
        findsOneWidget,
      );

      await press(tester, check);
      await tester.pumpAndSettle();
      expect(failure("It isn't there yet."), findsOneWidget);

      await press(tester, find.text('Send again'));
      await tester.pumpAndSettle();
      expect(remote.calls.where((c) => c.startsWith('post')), hasLength(2));
      expect(posted, isEmpty);
    });

    testWidgets('every look the user asks for says once what it came '
        'to', (tester) async {
      const unanswered = "The server didn't answer. If it's still working";
      const notThere = "It isn't there yet.";
      const noAnswer =
          "The server still isn't answering. Check your connection, then "
          'check again.';
      await pumpScreen(tester);
      await sendLink(tester);
      await tester.pumpAndSettle();
      Element banner() => tester.element(find.byType(BgeInlineBanner));

      for (final (answer, before, after) in [
        (refused(PluginRefusalCode.artifactNotFound), unanswered, notThere),
        // The same again is news all the same: a new banner, read out again.
        (refused(PluginRefusalCode.artifactNotFound), notThere, notThere),
        (const PluginTransientException('lost'), notThere, noAnswer),
        (const PluginTransientException('lost'), noAnswer, noAnswer),
      ]) {
        final look = Completer<PluginArtifactReview>();
        remote.onFetch = (_) => look.future;
        final shown = banner();

        await press(tester, check);
        expect(failure(before), findsOneWidget);
        expect(banner(), same(shown));

        look.completeError(answer);
        await tester.pumpAndSettle();
        expect(failure(after), findsOneWidget);
        expect(banner(), isNot(same(shown)));
      }
    });

    testWidgets('goes on once the server has it', (tester) async {
      await pumpScreen(tester);
      await sendLink(tester);
      await tester.pumpAndSettle();
      remote.onFetch = (_) async => review();

      await press(tester, check);

      expect(posted, [sha]);
    });

    testWidgets('Check again keeps focus while it asks', (tester) async {
      await pumpScreen(tester);
      await sendLink(tester);
      await tester.pumpAndSettle();
      final look = Completer<PluginArtifactReview>();
      remote.onFetch = (_) => look.future;
      focusOf(tester, check).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('Checking…'), findsOneWidget);
      expect(focusOf(tester, check).hasPrimaryFocus, isTrue);

      look.completeError(const PluginForbiddenException('no'));
      await tester.pumpAndSettle();
      expect(failure("Your role can't add plugins."), findsOneWidget);
      expect(focusOf(tester, submit).hasPrimaryFocus, isTrue);
    });
  });

  testWidgets('sends nothing while offline', (tester) async {
    final offline = ValueNotifier(true);
    addTearDown(offline.dispose);
    await pumpScreen(tester, offline: offline);

    await sendLink(tester);

    expect(
      tester
          .widget<FilledButton>(
            find.descendant(of: submit, matching: find.byType(FilledButton)),
          )
          .onPressed,
      isNull,
    );
    expect(remote.calls, isEmpty);
  });

  testWidgets('leaving stops the post, and its answer goes nowhere', (
    tester,
  ) async {
    await pumpScreen(tester);
    final chosen = FakePickedFile();
    picker.onPick = () async => chosen;
    final post = Completer<PluginArtifactReview>();
    var stopped = false;
    remote.onPost = (_, {onSendProgress, cancelled}) {
      unawaited(cancelled!.then((_) => stopped = true));
      return post.future;
    };
    await sendFile(tester);

    await tester.pumpWidget(const SizedBox());
    expect((stopped, chosen.releases), (true, 0));
    post.complete(review());
    await tester.pump();

    expect(chosen.releases, 1);
    expect(posted, isEmpty);
  });

  testWidgets('an answer under another page goes on once the user is back', (
    tester,
  ) async {
    await pumpScreen(tester);
    final (post, _) = holdPost();
    await sendLink(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    post.complete(review());
    await tester.pump();
    expect(posted, isEmpty);

    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(posted, [sha]);
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) screen([
      void Function()? seed,
    ]) => (tester, theme) {
      seed?.call();
      return pumpScreen(tester, theme: theme);
    };

    auditScreen(
      'link',
      pump: screen(),
      arrange: (tester) async => expect(link, findsOneWidget),
    );

    auditScreen(
      'file, with one too large',
      pump: screen(() => picker.onPick = () async => FakePickedFile()),
      arrange: (tester) async {
        await chooseFile(tester);
        picker.onPick = () async => FakePickedFile(
          length: PluginArtifactRemoteDataSource.maxArtifactBytes + 1,
        );
        await press(tester, file);
        expect(find.textContaining('This file is'), findsOneWidget);
      },
    );

    auditScreen(
      'sending a link',
      pump: (tester, theme) =>
          pumpScreen(tester, theme: theme, hasPicker: false),
      settle: false,
      arrange: (tester) async {
        holdPost();
        await sendLink(tester);
        expect(find.byKey(PluginAddScreen.progressKey), findsOneWidget);
      },
    );

    auditScreen(
      'sending a file',
      pump: screen(),
      // The disabled Link and File segments: the button merges them, so the
      // check can't tell that they are disabled.
      textContrast: false,
      settle: false,
      arrange: (tester) async {
        final (_, report) = holdPost();
        await sendFile(tester);
        report()(37, 100);
        await tester.pump();
        expect(find.text('Uploading, 37%'), findsOneWidget);
      },
    );

    auditScreen(
      'refused',
      pump: screen(
        () =>
            remote.onPost = (_, {onSendProgress, cancelled}) async =>
                throw refused(
                  PluginRefusalCode.manifestInvalid,
                  issues: const [
                    PluginManifestIssue(
                      code: 'INVALID_VALUE',
                      path: 'permissions.0.slug',
                      message: 'Expected a permission slug',
                    ),
                  ],
                ),
      ),
      arrange: (tester) async {
        await sendLink(tester);
        await tester.pumpAndSettle();
        expect(failure('Expected a permission slug'), findsOneWidget);
      },
    );

    auditScreen(
      'unanswered',
      pump: screen(
        () => remote
          ..onPost = ((_, {onSendProgress, cancelled}) async =>
              throw const PluginTransientException('lost'))
          ..onFetch = (_) async =>
              throw refused(PluginRefusalCode.artifactNotFound),
      ),
      arrange: (tester) async {
        await sendLink(tester);
        await tester.pumpAndSettle();
        expect(check, findsOneWidget);
      },
    );
  });
}
