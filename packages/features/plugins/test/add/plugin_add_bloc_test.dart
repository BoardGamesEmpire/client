import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/plugins.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_artifacts.dart';

const int _tooLarge = PluginArtifactRemoteDataSource.maxArtifactBytes + 1;

void main() {
  late FakePluginArtifactRemote remote;
  late FakePluginArtifactPicker picker;
  late PluginAddBloc bloc;

  setUp(() {
    remote = FakePluginArtifactRemote();
    picker = FakePluginArtifactPicker(() async => null);
    bloc = PluginAddBloc(remote: remote, picker: picker);
    addTearDown(() => bloc.close());
  });

  Future<void> send(PluginAddEvent event) async {
    bloc.add(event);
    await pumpEventQueue();
  }

  Future<FakePickedFile> choose({
    String name = 'bgg.tgz',
    int length = 2048,
  }) async {
    final file = FakePickedFile(name: name, length: length);
    picker.onPick = () async => file;
    await send(const PluginAddFileRequested());
    return file;
  }

  const link = PluginAddSubmitted(
    sha256: sha,
    url: 'https://plugins.example.com/bgg.tgz',
  );
  const upload = PluginAddSubmitted(sha256: sha);

  group('the chosen file', () {
    test('is offered, and released once another is taken', () async {
      final first = await choose(name: 'one.tgz');
      expect(
        bloc.state,
        const PluginAddEditing(
          file: PluginAddFile(name: 'one.tgz', length: 2048),
        ),
      );

      final second = await choose(name: 'two.tgz');

      expect(bloc.state.file?.name, 'two.tgz');
      expect((first.releases, second.releases), (1, 0));
    });

    test('is released at once when it is too large, and an earlier choice '
        'stays', () async {
      final first = await choose();
      final large = await choose(length: _tooLarge);

      expect(bloc.state.file?.length, 2048);
      expect(bloc.state.fileProblem, const PluginAddFileTooLarge(_tooLarge));
      expect((first.releases, large.releases), (0, 1));

      await choose(length: _tooLarge - 1);
      expect(bloc.state.fileProblem, isNull);
    });

    test('stays when the picker is closed or fails', () async {
      final file = await choose();

      picker.onPick = () async => null;
      await send(const PluginAddFileRequested());
      expect(bloc.state.fileProblem, isNull);

      picker.onPick = () async =>
          throw const PluginArtifactUnreadableException('gone');
      await send(const PluginAddFileRequested());

      expect(bloc.state.fileProblem, const PluginAddFileUnreadable());
      expect(bloc.state.file?.name, 'bgg.tgz');
      expect(file.releases, 0);
    });

    test('is not called unreadable while another pick is open', () async {
      final first = Completer<PickedPluginArtifact?>();
      final picks = <Future<PickedPluginArtifact?> Function()>[
        () => first.future,
        () async => throw StateError('already active'),
      ];
      picker.onPick = () => picks.removeAt(0)();

      bloc
        ..add(const PluginAddFileRequested())
        ..add(const PluginAddFileRequested());
      await pumpEventQueue();
      expect(bloc.state, const PluginAddEditing());

      first.complete(FakePickedFile());
      await pumpEventQueue();
      expect(bloc.state.file?.name, 'bgg.tgz');
      expect(bloc.state.fileProblem, isNull);

      picker.onPick = () async => throw StateError('broken');
      await send(const PluginAddFileRequested());
      expect(bloc.state.fileProblem, const PluginAddFileUnreadable());
    });

    test('can come from a second pick while the first never answers', () async {
      picker.onPick = () => Completer<PickedPluginArtifact?>().future;
      await send(const PluginAddFileRequested());

      await choose(name: 'two.tgz');

      expect(bloc.state.file?.name, 'two.tgz');
    });

    test('is released on close', () async {
      final file = await choose();

      await bloc.close();
      await pumpEventQueue();

      expect(file.releases, 1);
    });

    test('is released as it arrives once the bloc has closed', () async {
      final picked = Completer<PickedPluginArtifact?>();
      picker.onPick = () => picked.future;
      await send(const PluginAddFileRequested());

      await bloc.close();
      final file = FakePickedFile();
      picked.complete(file);
      await pumpEventQueue();

      expect(file.releases, 1);
    });

    test('is not released while a post reads it', () async {
      final file = await choose();
      final post = Completer<PluginArtifactReview>();
      var stopped = false;
      remote.onPost = (_, {onSendProgress, cancelled}) {
        unawaited(cancelled!.then((_) => stopped = true));
        return post.future;
      };
      await send(upload);

      unawaited(bloc.close());
      await pumpEventQueue();
      expect((stopped, file.releases), (true, 0));

      post.completeError(const PluginPostCancelledException('stopped'));
      await pumpEventQueue();
      expect(file.releases, 1);
    });

    test('replaced by a pick that lands during a post is released after '
        'it', () async {
      final file = await choose();
      final picked = Completer<PickedPluginArtifact?>();
      picker.onPick = () => picked.future;
      await send(const PluginAddFileRequested());
      final post = Completer<PluginArtifactReview>();
      remote.onPost = (_, {onSendProgress, cancelled}) => post.future;
      await send(upload);

      picked.complete(FakePickedFile(name: 'two.tgz'));
      await pumpEventQueue();
      expect(bloc.state, isA<PluginAddSending>());
      expect(bloc.state.file?.name, 'two.tgz');
      expect(file.releases, 0);

      post.completeError(refused(PluginRefusalCode.uploadInvalid));
      await pumpEventQueue();
      expect(file.releases, 1);
    });
  });

  group('a post', () {
    test('names the link and the checksum, and comes through', () async {
      remote.onPost = (_, {onSendProgress, cancelled}) async => review();

      await send(link);

      expect(remote.calls, [
        'post(https://plugins.example.com/bgg.tgz, $sha)',
      ]);
      expect(bloc.state, const PluginAddPosted(sha));
    });

    test('sent twice goes once', () async {
      remote.onPost = (_, {onSendProgress, cancelled}) async => review();

      bloc
        ..add(link)
        ..add(link);
      await pumpEventQueue();

      expect(remote.calls, hasLength(1));
    });

    test('with no file and no link sends nothing', () async {
      await send(upload);

      expect(remote.calls, isEmpty);
      expect(bloc.state, const PluginAddEditing());
    });

    test('says how far an upload is, in whole percents', () async {
      await choose();
      late void Function(int, int) report;
      remote.onPost = (_, {onSendProgress, cancelled}) {
        report = onSendProgress!;
        return Completer<PluginArtifactReview>().future;
      };
      await send(upload);
      double? progress() => (bloc.state as PluginAddSending).progress;
      expect(progress(), 0);

      report(1, 3);
      expect(progress(), 0.33);
      report(9999, 10000);
      expect(progress(), 0.99);
      report(10000, 10000);
      expect(progress(), 1);
      report(0, 0);
      expect(progress(), isNull);
      report(5, -1);
      expect(progress(), isNull);
    });

    test('of a link has no progress', () async {
      Object? listener = 'unset';
      remote.onPost = (_, {onSendProgress, cancelled}) {
        listener = onSendProgress;
        return Completer<PluginArtifactReview>().future;
      };

      await send(link);

      expect(listener, isNull);
      expect(bloc.state, const PluginAddSending(upload: false));
    });

    test('stops when cancelled, and keeps the file', () async {
      final file = await choose();
      remote.onPost = (_, {onSendProgress, cancelled}) async {
        await cancelled;
        throw const PluginPostCancelledException('stopped');
      };
      await send(upload);

      await send(const PluginAddCancelled());

      expect(bloc.state, isA<PluginAddEditing>());
      expect((bloc.state as PluginAddEditing).failure, isNull);
      expect(bloc.state.file?.name, 'bgg.tgz');
      expect(file.releases, 0);
    });

    for (final (name, error, matcher) in <(String, Object, Matcher)>[
      (
        'refused',
        refused(PluginRefusalCode.uploadInvalid),
        isA<PluginAddRefused>().having(
          (f) => f.refusal.code,
          'code',
          PluginRefusalCode.uploadInvalid,
        ),
      ),
      (
        'forbidden',
        const PluginForbiddenException('no', statusCode: 403),
        isA<PluginAddForbidden>(),
      ),
      (
        'unreadable',
        const PluginArtifactUnreadableException('gone'),
        isA<PluginAddUnreadable>(),
      ),
      (
        'failed',
        const PluginPermanentException('odd'),
        isA<PluginAddFailed>(),
      ),
    ]) {
      test('that is $name keeps the file, and an edit retires why', () async {
        final file = await choose();
        remote.onPost = (_, {onSendProgress, cancelled}) async =>
            Error.throwWithStackTrace(error, StackTrace.current);

        await send(upload);

        expect((bloc.state as PluginAddEditing).failure, matcher);
        expect(bloc.state.file?.name, 'bgg.tgz');
        expect(file.releases, 0);
        expect(remote.calls, hasLength(1));

        await send(const PluginAddEdited());
        expect((bloc.state as PluginAddEditing).failure, isNull);
      });
    }

    test('that lands after the bloc closed does nothing', () async {
      final post = Completer<PluginArtifactReview>();
      remote.onPost = (_, {onSendProgress, cancelled}) => post.future;
      await send(link);
      final states = <PluginAddState>[];
      bloc.stream.listen(states.add);

      unawaited(bloc.close());
      post.completeError(const PluginTransientException('lost'));
      await pumpEventQueue();

      expect(states, isEmpty);
      expect(remote.calls, hasLength(1));
    });
  });

  group('a post with no answer', () {
    setUp(() {
      remote.onPost = (_, {onSendProgress, cancelled}) async =>
          throw const PluginTransientException('lost');
    });

    PluginRefusedException missing() =>
        refused(PluginRefusalCode.artifactNotFound);

    test('has come through when the server has it', () async {
      remote.onFetch = (_) async => review();

      await send(link);

      expect(remote.calls.last, 'fetch($sha)');
      expect(bloc.state, const PluginAddPosted(sha));
    });

    test('is unanswered when the server does not have it, and says so once '
        'asked', () async {
      remote.onFetch = (_) async => throw missing();
      final states = <PluginAddState>[];
      bloc.stream.listen(states.add);

      await send(link);
      expect(states, const [
        PluginAddSending(upload: false),
        PluginAddUnanswered(sha256: sha, checking: true),
        PluginAddUnanswered(sha256: sha, checking: false),
      ]);
      states.clear();

      await send(const PluginAddCheckRequested());
      await send(const PluginAddCheckRequested());
      expect(states, const [
        PluginAddUnanswered(sha256: sha, checking: true),
        PluginAddUnanswered(
          sha256: sha,
          checking: false,
          lastLook: PluginAddLook.notThere,
          looks: 1,
        ),
        // What the last look came to stays while the next one is under way.
        PluginAddUnanswered(
          sha256: sha,
          checking: true,
          lastLook: PluginAddLook.notThere,
          looks: 1,
        ),
        PluginAddUnanswered(
          sha256: sha,
          checking: false,
          lastLook: PluginAddLook.notThere,
          looks: 2,
        ),
      ]);

      remote.onFetch = (_) async => review();
      await send(const PluginAddCheckRequested());
      expect(bloc.state, const PluginAddPosted(sha));
    });

    test('stays unanswered when the look is not answered either', () async {
      remote.onFetch = (_) async =>
          throw const PluginTransientException('lost');

      await send(link);
      expect(
        bloc.state,
        const PluginAddUnanswered(sha256: sha, checking: false),
      );

      await send(const PluginAddCheckRequested());
      expect(
        bloc.state,
        const PluginAddUnanswered(
          sha256: sha,
          checking: false,
          lastLook: PluginAddLook.noAnswer,
          looks: 1,
        ),
      );
    });

    test('is over once the caller may not look', () async {
      remote.onFetch = (_) async =>
          throw const PluginForbiddenException('no', statusCode: 403);

      await send(link);

      expect(
        (bloc.state as PluginAddEditing).failure,
        isA<PluginAddForbidden>(),
      );
    });

    for (final code in [
      PluginRefusalCode.installAuthority,
      PluginRefusalCode.manifestInvalid,
      PluginRefusalCode.unknownCorePermission,
      PluginRefusalCode.forbiddenPermission,
      PluginRefusalCode.analysisUnavailable,
    ]) {
      test('is over once the look is refused with ${code.name}', () async {
        remote.onFetch = (_) async => throw refused(code);

        await send(link);

        expect(
          (bloc.state as PluginAddEditing).failure,
          isA<PluginAddRefused>().having((f) => f.refusal.code, 'code', code),
        );
      });
    }

    test('can be sent again, and is forgotten on an edit', () async {
      remote.onFetch = (_) async => throw missing();
      await send(link);

      await send(link);
      expect(remote.calls.where((c) => c.startsWith('post')), hasLength(2));
      expect(bloc.state, isA<PluginAddUnanswered>());

      await send(const PluginAddEdited());
      expect(bloc.state, const PluginAddEditing());
    });

    test('is not looked for once cancelled', () async {
      remote.onPost = (_, {onSendProgress, cancelled}) async {
        await cancelled;
        throw const PluginTransientException('lost');
      };
      await send(link);

      await send(const PluginAddCancelled());

      expect(bloc.state, const PluginAddEditing());
      expect(remote.calls, hasLength(1));
    });
  });
}
