import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:profile/src/names/your_name_cubit.dart';

import '../support/recording_logger.dart';

AuthServerException _status(int status) =>
    AuthServerException(message: 'no', statusCode: status);

void main() {
  late List<String> calls;
  late List<OwnNamesPatch> sent;
  late RecordingLogger logger;

  /// What the next save answers. Null is a success.
  Exception? saveError;
  Exception? reloadError;
  Completer<void>? heldSave;

  /// Holds each reload in turn, while there are any left.
  late List<Completer<void>> heldReloads;

  setUp(() {
    heldReloads = [];
    calls = [];
    sent = [];
    logger = RecordingLogger();
    saveError = null;
    reloadError = null;
    heldSave = null;
  });

  YourNameCubit build({
    String? firstName = 'Ada',
    String? lastName = 'Lovelace',
    Future<bool> Function()? confirmSession,
  }) {
    final cubit = YourNameCubit(
      firstName: firstName,
      lastName: lastName,
      save: (patch) async {
        calls.add('save');
        sent.add(patch);
        await heldSave?.future;
        if (saveError case final error?) throw error;
      },
      reloadSession: () async {
        calls.add('reload');
        if (heldReloads.isNotEmpty) await heldReloads.removeAt(0).future;
        if (reloadError case final error?) throw error;
      },
      confirmSession: confirmSession,
      logger: logger,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  group('what is sent', () {
    for (final (what, first, last, patch) in [
      (
        'a changed first name alone',
        'Grace',
        'Lovelace',
        const OwnNamesPatch(firstName: SettingValue.set('Grace')),
      ),
      (
        'a changed last name alone',
        'Ada',
        'Hopper',
        const OwnNamesPatch(lastName: SettingValue.set('Hopper')),
      ),
      (
        'names trimmed',
        '  Grace ',
        ' Lovelace ',
        const OwnNamesPatch(firstName: SettingValue.set('Grace')),
      ),
      (
        'an emptied name as a clear',
        '',
        'Lovelace',
        const OwnNamesPatch(firstName: SettingValue.clear()),
      ),
      (
        'a name left as spaces as a clear',
        'Ada',
        '   ',
        const OwnNamesPatch(lastName: SettingValue.clear()),
      ),
    ]) {
      test(what, () async {
        final cubit = build();
        await cubit.submit(firstName: first, lastName: last);

        expect(sent, [patch]);
        expect(cubit.state, const YourNameState(saved: true));
      });
    }

    // The session can be behind the server: the read after an earlier save
    // failed, or the names were changed on another device.
    test('both, with nothing changed, as the session may be out of date, and '
        'then nothing more', () async {
      var asked = 0;
      final cubit = build(
        lastName: null,
        confirmSession: () async {
          asked++;
          return true;
        },
      );
      await cubit.submit(firstName: ' Ada ', lastName: ' ');

      const both = OwnNamesPatch(
        firstName: SettingValue.set('Ada'),
        lastName: SettingValue.clear(),
      );
      expect(sent, const [both]);
      expect(cubit.state, const YourNameState(saved: true));

      cubit.edited();
      await cubit.submit(firstName: 'Ada', lastName: '');
      expect(sent, hasLength(1));
      expect(asked, 1);
      expect(cubit.state, const YourNameState(saved: true));
    });

    test(
      'with nothing changed and the save failing, it does not say saved',
      () async {
        saveError = const AuthNetworkException(message: 'down');
        final cubit = build();
        await cubit.submit(firstName: 'Ada', lastName: 'Lovelace');

        expect(cubit.state.saved, isFalse);
        expect(cubit.state.failure, isNotNull);
      },
    );

    test('with nothing changed since a save of one, the other', () async {
      final cubit = build();
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

      expect(
        sent.last,
        const OwnNamesPatch(lastName: SettingValue.set('Lovelace')),
      );
      expect(sent, hasLength(2));
    });

    test(
      'a name the server holds with spaces round it, without them',
      () async {
        final cubit = build(firstName: ' Ada ');
        await cubit.submit(firstName: 'Ada', lastName: 'Lovelace');

        expect(sent, const [OwnNamesPatch(firstName: SettingValue.set('Ada'))]);
      },
    );

    test('after a save, only what differs from what was saved', () async {
      final cubit = build();
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
      await cubit.submit(firstName: 'Grace', lastName: 'Hopper');
      await cubit.submit(firstName: 'Ada', lastName: 'Hopper');

      expect(sent.skip(1), const [
        OwnNamesPatch(lastName: SettingValue.set('Hopper')),
        OwnNamesPatch(firstName: SettingValue.set('Ada')),
      ]);
    });

    // The server may have stored a save that got no usable answer, so the
    // name it had before is a change too.
    for (final (what, error) in [
      ('no answer', const AuthNetworkException(message: 'down')),
      ('a server fault', _status(500)),
    ]) {
      test('a name put back after $what is sent again', () async {
        final cubit = build();
        saveError = error;
        await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
        saveError = null;
        await cubit.submit(firstName: 'Ada', lastName: 'Lovelace');

        expect(
          sent.last,
          const OwnNamesPatch(firstName: SettingValue.set('Ada')),
        );
        expect(sent, hasLength(2));
      });
    }

    test('a name put back after a refusal is not, where a save here stored '
        'it', () async {
      final cubit = build();
      await cubit.submit(firstName: 'Grace', lastName: 'Hopper');
      saveError = _status(400);
      await cubit.submit(firstName: 'Ada', lastName: 'Hopper');
      await cubit.submit(firstName: 'Grace', lastName: 'Hopper');

      expect(sent, hasLength(2));
      expect(cubit.state, const YourNameState(saved: true));
    });
  });

  group('the session check', () {
    test('is asked before the write', () async {
      final cubit = build(
        confirmSession: () async {
          calls.add('confirm');
          return true;
        },
      );
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

      expect(calls, ['confirm', 'save', 'reload']);
    });

    for (final (what, confirm) in <(String, Future<bool> Function())>[
      ('a no', () async => false),
      ('a throw', () async => throw StateError('lost')),
    ]) {
      test('$what sends nothing', () async {
        final cubit = build(confirmSession: confirm);
        await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

        expect(calls, isEmpty);
        expect(
          cubit.state,
          const YourNameState(
            failure: YourNameFailure(YourNameFailureReason.unreachable),
          ),
        );
      });
    }
  });

  group('reading the session again', () {
    test('it says saved first', () async {
      final cubit = build();
      final states = <YourNameState>[];
      final sub = cubit.stream.listen(states.add);
      addTearDown(sub.cancel);

      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
      await pumpEventQueue();

      expect(calls, ['save', 'reload']);
      expect(states, const [
        YourNameState(saving: true),
        YourNameState(saved: true),
      ]);
    });

    test('a failed read still says saved', () async {
      reloadError = const AuthNetworkException(message: 'down');
      final cubit = build();
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

      expect(calls, ['save', 'reload']);
      expect(cubit.state, const YourNameState(saved: true));
      expect(logger.lines.single.level, 'warn');
    });

    test('one read at a time, so that a slow one never lands over the one '
        'after a later save', () async {
      final slow = Completer<void>();
      heldReloads = [slow];
      final cubit = build();
      final first = cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
      await pumpEventQueue();
      expect(cubit.state, const YourNameState(saved: true));
      final second = cubit.submit(firstName: 'Gracie', lastName: 'Lovelace');
      await pumpEventQueue();

      // The later save is not held up, only its read.
      expect(cubit.state, const YourNameState(saved: true));
      expect(calls, ['save', 'reload', 'save']);

      slow.complete();
      await Future.wait([first, second]);
      expect(calls, ['save', 'reload', 'save', 'reload']);
    });

    test('a save that lands after the page closed still reads it', () async {
      heldSave = Completer<void>();
      final cubit = build();
      final submit = cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
      await pumpEventQueue();
      await cubit.close();
      heldSave!.complete();
      await submit;

      expect(calls, ['save', 'reload']);
    });

    test('a 401 reads it too, and still says it failed', () async {
      saveError = _status(401);
      reloadError = const AuthNetworkException(message: 'down');
      final cubit = build();
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

      expect(calls, ['save', 'reload']);
      expect(
        cubit.state,
        const YourNameState(
          failure: YourNameFailure(YourNameFailureReason.failed),
        ),
      );
    });

    // The server may have stored it, and the next page is filled in from the
    // session.
    for (final (what, error, reason) in [
      ('a 500', _status(500), YourNameFailureReason.failed),
      (
        'no answer',
        const AuthNetworkException(message: 'down'),
        YourNameFailureReason.unreachable,
      ),
    ]) {
      for (final reloadFails in [false, true]) {
        test('$what reads it too, and still says it failed, the read '
            '${reloadFails ? 'failing' : 'landing'}', () async {
          saveError = error;
          if (reloadFails) {
            reloadError = const AuthNetworkException(message: 'down');
          }
          final cubit = build();
          await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

          expect(calls, ['save', 'reload']);
          expect(
            cubit.state,
            YourNameState(failure: YourNameFailure(reason)),
          );
        });
      }
    }

    test('a refusal does not', () async {
      saveError = _status(403);
      final cubit = build();
      await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

      expect(calls, ['save']);
    });
  });

  group('failures', () {
    for (final (error, failure) in [
      (
        const AuthRateLimitedException(retryAfter: Duration(seconds: 30)),
        const YourNameFailure(
          YourNameFailureReason.rateLimited,
          retryAfter: Duration(seconds: 30),
        ),
      ),
      (_status(400), const YourNameFailure(YourNameFailureReason.rejected)),
      (_status(422), const YourNameFailure(YourNameFailureReason.rejected)),
      (_status(403), const YourNameFailure(YourNameFailureReason.refused)),
      (
        const AuthNetworkException(message: 'down'),
        const YourNameFailure(YourNameFailureReason.unreachable),
      ),
      (_status(500), const YourNameFailure(YourNameFailureReason.failed)),
      (_status(404), const YourNameFailure(YourNameFailureReason.failed)),
    ]) {
      test('$error is ${failure.reason}', () async {
        saveError = error;
        final cubit = build();
        await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

        expect(cubit.state, YourNameState(failure: failure));
      });
    }
  });

  test('a second submit while one is out sends nothing', () async {
    heldSave = Completer<void>();
    final cubit = build();
    final first = cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
    await cubit.submit(firstName: 'Grace', lastName: 'Hopper');
    heldSave!.complete();
    await first;

    expect(sent, hasLength(1));
  });

  test('an edit retires the outcome, and not a save in flight', () async {
    final cubit = build();
    await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
    cubit.edited();
    expect(cubit.state, const YourNameState());

    heldSave = Completer<void>();
    final submit = cubit.submit(firstName: 'Ada', lastName: 'Lovelace');
    cubit.edited();
    expect(cubit.state, const YourNameState(saving: true));
    heldSave!.complete();
    await submit;
  });

  test('an error that is no answer of the repository is logged by its type '
      'alone', () async {
    saveError = const FormatException('Grace');
    final cubit = build();
    await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

    final line = logger.lines.single;
    expect(line.level, 'error');
    expect(line.message, contains('FormatException'));
    expect(line.message, isNot(contains('Grace')));
    expect(line.error, isNull);
    expect(
      cubit.state,
      const YourNameState(
        failure: YourNameFailure(YourNameFailureReason.failed),
      ),
    );
  });

  test('no name is logged', () async {
    saveError = _status(500);
    reloadError = Exception('Grace');
    final cubit = build(confirmSession: () async => true);
    await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');
    saveError = null;
    await cubit.submit(firstName: 'Grace', lastName: 'Lovelace');

    expect(logger.lines, isNotEmpty);
    for (final line in logger.lines) {
      expect('${line.message} ${line.error}', isNot(contains('Grace')));
    }
  });
}
