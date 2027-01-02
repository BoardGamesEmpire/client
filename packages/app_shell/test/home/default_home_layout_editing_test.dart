import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// One request, for the test to answer.
class _Request {
  _Request(this.what, {this.layout, this.baseVersion});

  final String what;
  final HomeLayout? layout;
  final int? baseVersion;
  final _answer = Completer<VersionedHomeLayout?>();

  void answer(VersionedHomeLayout? stored) => _answer.complete(stored);

  void fail(Object error) => _answer.completeError(error);

  @override
  String toString() => '$what $layout over $baseVersion';
}

/// A server whose answers the test gives.
class _Remote extends Fake implements HomeLayoutRemoteDataSource {
  final List<_Request> requests = [];

  Future<VersionedHomeLayout?> _send(_Request request) {
    requests.add(request);
    return request._answer.future;
  }

  @override
  Future<VersionedHomeLayout?> fetchDefault() => _send(_Request('read'));

  @override
  Future<VersionedHomeLayout> saveDefault(
    HomeLayout layout, {
    required int? baseVersion,
  }) async => (await _send(
    _Request('save', layout: layout, baseVersion: baseVersion),
  ))!;

  @override
  Future<void> removeDefault({required int baseVersion}) =>
      _send(_Request('remove', baseVersion: baseVersion));
}

/// A layout of one section for each letter of [ids].
HomeLayout _of(String ids) =>
    HomeLayout([for (final id in ids.split('')) HomeLayoutEntry('core.$id')]);

VersionedHomeLayout _at(int version, String ids) =>
    VersionedHomeLayout(layout: _of(ids), version: version);

/// What is known of the default, as the editor says it.
HomeLayouts _known(String? ids, {int adoption = 0, int dropped = 0}) =>
    HomeLayouts(
      own: ids == null ? null : _of(ids),
      everRead: true,
      adoption: adoption,
      dropped: dropped,
    );

const _noAnswer = HomeLayoutTransientException('no answer');
const _refused = HomeLayoutPermanentException('not yours', statusCode: 403);

/// The editor as the page has it, over a [remote] the test answers for.
class _Page {
  _Page(this.time, {this._confirmSession});

  final FakeAsync time;
  final Future<bool> Function()? _confirmSession;
  final remote = _Remote();
  late final editing = DefaultHomeLayoutEditing(
    remote: remote,
    confirmSession: _confirmSession,
  );

  /// What the page heard, in order: each [HomeLayouts], each error of theirs,
  /// and 'failed' for each failure.
  final heard = <Object>[];

  /// How many requests [next] has given.
  int _taken = 0;

  /// Listens, as the page does when it opens.
  StreamSubscription<HomeLayouts> listen() {
    final subscription = editing.watch().listen(
      heard.add,
      onError: heard.add,
    );
    time.flushMicrotasks();
    return subscription;
  }

  /// Opens on [held], or on no default, and forgets what it has heard.
  void open({VersionedHomeLayout? held}) {
    editing.failures.listen((_) => heard.add('failed'));
    listen();
    answer(next('read'), held);
    heard.clear();
  }

  /// The next request, which has to be out, and be [what].
  _Request next(String what) {
    expect(remote.requests.length, greaterThan(_taken), reason: 'no $what');
    final request = remote.requests[_taken++];
    expect(request.what, what);
    return request;
  }

  void nothingMoreSent() => expect(remote.requests.skip(_taken), isEmpty);

  void answer(_Request request, VersionedHomeLayout? stored) {
    request.answer(stored);
    time.flushMicrotasks();
  }

  void fail(_Request request, [Object error = _noAnswer]) {
    request.fail(error);
    time.flushMicrotasks();
  }

  /// Loses [request]'s answer, and the one to what the server holds since.
  void lose(_Request request) {
    fail(request);
    fail(next('read'));
  }

  /// Saves the layout of [ids], or the app's own for null, and gives what
  /// that answered, which it has to have by now.
  bool save(String? ids, {int adoption = 0}) {
    bool? taken;
    unawaited(
      editing
          .save(ids == null ? null : _of(ids), adoption: adoption)
          .then((answer) => taken = answer),
    );
    time.flushMicrotasks();
    return taken!;
  }

  void wait(int milliseconds) =>
      time.elapse(Duration(milliseconds: milliseconds));

  /// Leaves the page. What that answered is added to the list it gives.
  List<bool> close() {
    final answers = <bool>[];
    unawaited(editing.close().then(answers.add));
    time.flushMicrotasks();
    return answers;
  }
}

/// The admin's editor of the default home page (#1371), over a server that
/// answers when the test says so.
void main() {
  /// As `test`, with the page on fake time.
  void testPage(
    String what,
    void Function(_Page page) body, {
    Future<bool> Function()? confirmSession,
  }) => test(
    what,
    () =>
        fakeAsync((time) => body(_Page(time, confirmSession: confirmSession))),
  );

  group('reading', () {
    testPage("says the default the server holds, as the page's own", (page) {
      page
        ..listen()
        ..answer(page.next('read'), _at(4, 'ab'));

      expect(page.heard, [_known('ab')]);
    });

    testPage('says when the server has none', (page) {
      page
        ..listen()
        ..answer(page.next('read'), null);

      expect(page.heard, [_known(null)]);
    });

    testPage('opening the page reads once', (page) {
      // The page asks again as it opens, whatever it edits.
      page
        ..listen()
        ..editing.refresh();
      page.time.flushMicrotasks();

      page
        ..answer(page.next('read'), _at(4, 'ab'))
        ..nothingMoreSent();
      expect(page.heard, [_known('ab')]);
    });

    testPage(
      'a first read that fails is an error, and listening again reads again',
      (page) {
        final first = page.listen();
        page.fail(page.next('read'));
        expect(page.heard, [_noAnswer]);

        unawaited(first.cancel());
        page
          ..heard.clear()
          ..listen()
          ..answer(page.next('read'), _at(4, 'ab'));
        expect(page.heard, [_known('ab')]);
      },
    );

    testPage('listening again after a read says what is known, and sends '
        'nothing', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..listen()
        ..nothingMoreSent();

      expect(page.heard, [_known('ab')]);
    });

    testPage('a later read brings what another admin saved, with nothing lost '
        'to it', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.refresh();
      page.time.flushMicrotasks();
      page.answer(page.next('read'), _at(9, 'ba'));
      expect(page.heard, [_known('ba', adoption: 1)]);

      // And the next save is made from that one.
      expect(page.save('b', adoption: 1), isTrue);
      page.wait(1000);
      expect(page.next('save').baseVersion, 9);
    });

    testPage('a later read that finds the same layout says nothing', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.refresh();
      page.time.flushMicrotasks();
      page.answer(page.next('read'), _at(4, 'ab'));

      expect(page.heard, isEmpty);
    });

    testPage('a later read that fails keeps what is shown', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.refresh();
      page.time.flushMicrotasks();
      page.fail(page.next('read'));

      expect(page.heard, isEmpty);
    });

    for (final (moment, landing) in [
      ('before it is sent', (_Page page) {}),
      (
        'while it is on its way',
        (_Page page) {
          page
            ..wait(1000)
            ..next('save');
        },
      ),
      (
        'after its answer',
        (_Page page) {
          page
            ..wait(1000)
            ..answer(page.next('save'), _at(7, 'b'));
        },
      ),
    ]) {
      testPage('a read that started before a save, and lands $moment, changes '
          'nothing', (page) {
        page
          ..open(held: _at(4, 'ab'))
          ..editing.refresh();
        page.time.flushMicrotasks();
        final read = page.next('read');
        page.save('b');
        landing(page);
        page.heard.clear();

        page.answer(read, _at(5, 'cab'));

        expect(page.heard, isEmpty);
      });
    }

    for (final (order, land) in [
      (
        'before',
        (_Page page, _Request save, _Request read) => page
          ..answer(read, _at(4, 'ab'))
          ..answer(save, _at(7, 'b')),
      ),
      (
        'after',
        (_Page page, _Request save, _Request read) => page
          ..answer(save, _at(7, 'b'))
          ..answer(read, _at(4, 'ab')),
      ),
    ]) {
      testPage('a read that starts while a save is on its way, and lands '
          '$order its answer, changes nothing', (page) {
        page
          ..open(held: _at(4, 'ab'))
          ..save('b')
          ..wait(1000);
        final save = page.next('save');
        page.editing.refresh();
        page.time.flushMicrotasks();
        page.heard.clear();
        land(page, save, page.next('read'));

        expect(page.heard, isEmpty);
        // And the next save is made from the one that landed.
        page
          ..save('c')
          ..wait(5000);
        expect(page.next('save').baseVersion, 7);
      });
    }

    testPage("a read from before another admin's layout came changes nothing", (
      page,
    ) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.refresh();
      page.time.flushMicrotasks();
      final read = page.next('read');
      page
        ..save('b')
        ..wait(1000)
        ..fail(page.next('save'), HomeLayoutChangedException(_at(9, 'abc')))
        ..heard.clear()
        ..answer(read, _at(4, 'ab'));

      expect(page.heard, isEmpty);
    });

    testPage('a read from before a save whose answer was lost leaves that one '
        'ours', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.refresh();
      page.time.flushMicrotasks();
      final read = page.next('read');
      page
        ..save('ba')
        ..wait(1000)
        // The server took it, and nothing came back.
        ..lose(page.next('save'))
        ..answer(read, _at(4, 'ab'))
        ..save('b', adoption: 1)
        ..wait(5000)
        ..fail(page.next('save'), HomeLayoutChangedException(_at(7, 'ba')));

      expect(page.next('save').baseVersion, 7);
    });
  });

  group('saving', () {
    testPage('shows at once, and answers before it is sent', (page) {
      page.open(held: _at(4, 'ab'));

      expect(page.save('b'), isTrue);

      expect(page.heard, [_known('b')]);
      page.nothingMoreSent();
    });

    testPage("a layout with nothing in it is the app's own", (page) {
      page.open(held: _at(4, 'ab'));
      unawaited(page.editing.save(HomeLayout(const []), adoption: 0));
      page.time.flushMicrotasks();

      expect(page.heard, [_known(null)]);
      page.wait(1000);
      expect(page.next('remove').baseVersion, 4);
    });

    testPage(
      'five quick ones are one request, of the last, a second after it',
      (
        page,
      ) {
        page.open(held: _at(4, 'ab'));
        for (final ids in ['ba', 'b', 'bc', 'cb', 'c']) {
          page.wait(900);
          expect(page.save(ids), isTrue);
        }

        page
          ..wait(999)
          ..nothingMoreSent()
          ..wait(1);

        final sent = page.next('save');
        expect((sent.layout, sent.baseVersion), (_of('c'), 4));
        page
          ..answer(sent, _at(7, 'c'))
          ..wait(60000)
          ..nothingMoreSent();
      },
    );

    testPage('what is saved while a request is out goes once, with the version '
        'its answer gave', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000);
      final first = page.next('save');
      page
        ..save('b')
        ..save('bc')
        ..wait(30000)
        ..nothingMoreSent()
        ..heard.clear()
        ..answer(first, _at(7, 'ba'));

      final second = page.next('save');
      expect((second.layout, second.baseVersion), (_of('bc'), 7));
      // The answer is to an older save than the page shows.
      expect(page.heard, isEmpty);
      page
        ..answer(second, _at(12, 'bc'))
        ..wait(60000)
        ..nothingMoreSent();
      expect(page.heard, isEmpty);
    });

    testPage('one made as an answer arrives still waits its second', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000);
      final first = page.next('save');
      page
        ..wait(9500)
        ..save('b')
        ..wait(500)
        ..answer(first, _at(7, 'ba'))
        ..nothingMoreSent()
        ..wait(499)
        ..nothingMoreSent()
        ..wait(1);

      expect(page.next('save').layout, _of('b'));
    });

    testPage('one made soon after another goes out four seconds after it', (
      page,
    ) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000)
        ..answer(page.next('save'), _at(7, 'ba'))
        ..wait(500)
        ..save('b')
        ..wait(3499)
        ..nothingMoreSent()
        ..wait(1);
      expect(page.next('save').layout, _of('b'));
    });

    testPage("someone who goes on arranging stays within the server's limit of "
        '20 a minute', (page) {
      page.open(held: _at(1, 'ab'));
      final sentAt = <int>[];
      var version = 1;
      HomeLayout? last;
      // A press every second and a half, for three minutes.
      for (var at = 0; at < 180000; at += 100) {
        if (at % 1500 == 0) {
          last = _of('ab${at ~/ 1500}');
          page.save('ab${at ~/ 1500}');
        }
        page.wait(100);
        while (page.remote.requests.length > page._taken) {
          final sent = page.next('save');
          sentAt.add(at);
          page.answer(
            sent,
            VersionedHomeLayout(layout: sent.layout, version: version += 3),
          );
        }
      }

      for (final start in sentAt) {
        final within = sentAt.where((at) => at >= start && at < start + 61000);
        expect(within.length, lessThanOrEqualTo(20));
      }
      expect(sentAt.length, greaterThan(20));

      page.wait(4000);
      expect(page.next('save').layout, last);
    });

    testPage("the app's own takes the default away", (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save(null);
      expect(page.heard, [_known(null)]);

      page.wait(1000);
      final removal = page.next('remove');
      expect(removal.baseVersion, 4);
      page
        ..answer(removal, null)
        ..save('b')
        ..wait(5000);

      // With none there, the next is made from none.
      expect(page.next('save').baseVersion, isNull);
    });

    testPage('one made to a layout that has been replaced is refused', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.refresh();
      page.time.flushMicrotasks();
      page
        ..answer(page.next('read'), _at(9, 'ba'))
        ..heard.clear();

      expect(page.save('b'), isFalse);

      expect(page.heard, isEmpty);
      page
        ..wait(60000)
        ..nothingMoreSent();
    });

    testPage('a layout that could not be kept fails as it is sent', (page) {
      final twice = HomeLayout(const [
        HomeLayoutEntry('core.a'),
        HomeLayoutEntry('core.a'),
      ]);
      page.open(held: _at(4, 'ab'));
      unawaited(page.editing.save(twice, adoption: 0));
      page
        ..wait(1000)
        ..heard.clear()
        // The remote's own word on one, before any request.
        ..fail(page.next('save'), ArgumentError('two of one id'));

      expect(page.heard, [_known('ab', adoption: 1), 'failed']);
    });
  });

  group('a save that fails', () {
    for (final (why, error) in [
      ('refused', _refused),
      (
        'throttled',
        const HomeLayoutTransientException('slow down', statusCode: 429),
      ),
    ]) {
      testPage('$why puts the page back, then says so', (page) {
        page
          ..open(held: _at(4, 'ab'))
          ..save('b')
          ..wait(1000)
          ..heard.clear()
          ..fail(page.next('save'), error);

        // In this order, or the page would say it of the rows that go.
        expect(page.heard, [_known('ab', adoption: 1), 'failed']);
        page
          ..wait(60000)
          ..nothingMoreSent();
      });
    }

    /// Saves 'b' over 'ab', and loses its answer. The server is then asked.
    _Request saveLost(_Page page, [Object error = _noAnswer]) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('b')
        ..wait(1000)
        ..heard.clear()
        ..fail(page.next('save'), error);
      expect(page.heard, isEmpty, reason: 'not known yet');
      return page.next('read');
    }

    for (final (what, error) in [
      ('no answer', _noAnswer),
      ('a 504', const HomeLayoutTransientException('late', statusCode: 504)),
      (
        'an answer it cannot read',
        const HomeLayoutPermanentException('odd', statusCode: 200),
      ),
    ]) {
      testPage('with $what, but is in: nothing is said, and the next is made '
          'from it', (page) {
        page.answer(saveLost(page, error), _at(7, 'b'));
        expect(page.heard, isEmpty);

        page
          ..save('ba')
          ..wait(5000);
        expect(page.next('save').baseVersion, 7);
      });
    }

    testPage('with no answer, and is not in, puts the page back, then says '
        'so', (page) {
      page.answer(saveLost(page), _at(4, 'ab'));

      expect(page.heard, [_known('ab', adoption: 1), 'failed']);
      expect(page.close(), [false]);
    });

    testPage('with no answer, and in only after the server was asked, is not '
        "another admin's", (page) {
      page
        ..answer(saveLost(page), _at(4, 'ab'))
        ..save('ba', adoption: 1)
        ..wait(5000)
        ..heard.clear()
        ..fail(page.next('save'), HomeLayoutChangedException(_at(7, 'b')));

      final again = page.next('save');
      expect((again.layout, again.baseVersion), (_of('ba'), 7));
      expect(page.heard, isEmpty);
    });

    testPage("with no answer shows another admin's that is there instead", (
      page,
    ) {
      page.answer(saveLost(page), _at(9, 'abc'));
      expect(page.heard, [_known('abc', adoption: 1), 'failed']);

      page
        ..save('c', adoption: 1)
        ..wait(5000);
      expect(page.next('save').baseVersion, 9);
    });

    testPage('with no answer, nor one to what the server holds, goes back, '
        'and may be in', (page) {
      page.fail(saveLost(page));

      expect(page.heard, [_known('ab', adoption: 1), 'failed']);
      expect(page.close(), [true]);
    });

    testPage('with no answer, and another made while the server is asked, '
        'says nothing and sends that one', (page) {
      final asked = saveLost(page);
      page
        ..save('ba')
        ..heard.clear()
        ..answer(asked, _at(4, 'ab'))
        ..wait(4000);

      final second = page.next('save');
      expect((second.layout, second.baseVersion), (_of('ba'), 4));
      expect(page.heard, isEmpty);
    });

    testPage('a removal with no answer is in once the server has none', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save(null)
        ..wait(1000)
        ..heard.clear()
        ..fail(page.next('remove'))
        ..answer(page.next('read'), null);

      expect(page.heard, isEmpty);
      expect(page.close(), [true]);
    });

    testPage('is passed over when a newer one waits, which is sent', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000);
      final first = page.next('save');
      page
        ..save('b')
        ..heard.clear()
        ..fail(first)
        ..wait(4000);

      final second = page.next('save');
      expect((second.layout, second.baseVersion), (_of('b'), 4));
      page.answer(second, _at(7, 'b'));
      expect(page.heard, isEmpty);
    });

    testPage('goes back to what the server last held, not to what the page '
        'opened with', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000)
        ..answer(page.next('save'), _at(7, 'ba'))
        ..save('b')
        ..wait(5000)
        ..heard.clear()
        ..fail(page.next('save'), _refused);

      expect(page.heard, [_known('ba', adoption: 1), 'failed']);
    });
  });

  group('the default was changed by another admin', () {
    testPage("their layout takes the place of the page's, and a save that "
        'waits is dropped', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000);
      final first = page.next('save');
      page
        ..save('b')
        ..heard.clear()
        ..fail(first, HomeLayoutChangedException(_at(9, 'abc')));

      // Said by what was dropped, not as a failure.
      expect(page.heard, [_known('abc', adoption: 1, dropped: 1)]);
      page
        ..wait(60000)
        ..nothingMoreSent();

      expect(page.save('cab', adoption: 1), isTrue);
      page.wait(1000);
      expect(page.next('save').baseVersion, 9);
    });

    testPage('so does their taking it away', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000)
        ..heard.clear()
        ..fail(page.next('save'), const HomeLayoutChangedException(null));

      expect(page.heard, [_known(null, adoption: 1, dropped: 1)]);
    });

    testPage('a save of ours whose answer was lost is not theirs: the newer '
        'one is sent over it, once', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000)
        // The server took it, and nothing came back.
        ..lose(page.next('save'))
        ..save('b', adoption: 1)
        ..wait(5000)
        ..heard.clear()
        ..fail(page.next('save'), HomeLayoutChangedException(_at(7, 'ba')));

      final again = page.next('save');
      expect((again.layout, again.baseVersion), (_of('b'), 7));
      expect(page.heard, isEmpty);

      // And now someone else's.
      page.fail(again, HomeLayoutChangedException(_at(9, 'ba')));
      expect(page.heard, [_known('ba', adoption: 2, dropped: 1)]);
      page
        ..wait(60000)
        ..nothingMoreSent();
    });

    testPage('nor is a removal of ours whose answer was lost', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save(null)
        ..wait(1000)
        ..lose(page.next('remove'))
        ..save('b', adoption: 1)
        ..wait(5000)
        ..fail(page.next('save'), const HomeLayoutChangedException(null));

      final again = page.next('save');
      expect((again.layout, again.baseVersion), (_of('b'), null));
    });

    testPage('a layout of theirs this app can read nothing of is not our '
        'removal', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save(null)
        ..wait(1000)
        ..lose(page.next('remove'))
        ..save('b', adoption: 1)
        ..wait(5000)
        ..heard.clear()
        ..fail(
          page.next('save'),
          const HomeLayoutChangedException(
            VersionedHomeLayout(layout: null, version: 9),
          ),
        )
        ..nothingMoreSent();

      expect(page.heard, [_known(null, adoption: 2, dropped: 1)]);
    });

    for (final (since, adoption, dropped, hear) in [
      (
        'an answer',
        1,
        0,
        (_Page page) => page
          ..save('b', adoption: 1)
          ..wait(5000)
          ..answer(page.next('save'), _at(7, 'b')),
      ),
      (
        'their layout',
        2,
        1,
        (_Page page) => page
          ..save('b', adoption: 1)
          ..wait(5000)
          ..fail(page.next('save'), HomeLayoutChangedException(_at(7, 'abc'))),
      ),
      (
        'a read',
        1,
        0,
        (_Page page) {
          page.editing.refresh();
          page.time.flushMicrotasks();
          page.answer(page.next('read'), _at(4, 'ab'));
        },
      ),
    ]) {
      testPage('once the server has told, by $since, a layout like one of '
          'ours is theirs', (page) {
        page
          ..open(held: _at(4, 'ab'))
          ..save('ba')
          ..wait(1000)
          ..lose(page.next('save'));
        hear(page);
        page
          ..save('c', adoption: adoption)
          ..wait(5000)
          ..heard.clear()
          // Another admin saved what was once sent from here.
          ..fail(page.next('save'), HomeLayoutChangedException(_at(9, 'ba')))
          ..nothingMoreSent();

        expect(page.heard, [
          _known('ba', adoption: adoption + 1, dropped: dropped + 1),
        ]);
      });
    }
  });

  group("the app's own, with no version known", () {
    /// A page that shows a layout whose first save had no answer, so that it
    /// knows of no default to name.
    void openWithALostSave(_Page page) => page
      ..open()
      ..save('b')
      ..wait(1000)
      ..lose(page.next('save'))
      ..save('ba', adoption: 1)
      ..save(null, adoption: 1)
      ..wait(5000)
      ..heard.clear();

    testPage('reads first, and is done when there is none', (page) {
      openWithALostSave(page);
      page
        ..answer(page.next('read'), null)
        ..wait(60000)
        ..nothingMoreSent();

      expect(page.heard, isEmpty);
      expect(page.close(), [true]);
    });

    testPage('takes away a save of ours that had landed', (page) {
      openWithALostSave(page);
      page.answer(page.next('read'), _at(7, 'b'));
      // Asked for again, now that there is a version to name.
      final removal = page.next('remove');
      expect(removal.baseVersion, 7);
      page.answer(removal, null);

      expect(page.heard, isEmpty);
      expect(page.close(), [true]);
    });

    testPage('gives way to one another admin saved', (page) {
      openWithALostSave(page);
      page
        ..answer(page.next('read'), _at(9, 'abc'))
        ..nothingMoreSent();

      expect(page.heard, [_known('abc', adoption: 2, dropped: 1)]);
      // The first one may have been in before it.
      expect(page.close(), [true]);
    });
  });

  group('sendNow', () {
    testPage('sends what waits at once, and the page goes on', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('b')
        ..editing.sendNow()
        ..time.flushMicrotasks()
        ..answer(page.next('save'), _at(7, 'b'))
        ..save('ba')
        ..wait(5000);

      expect(page.next('save').baseVersion, 7);
    });

    testPage('waits for the request that is out, and for nothing else', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000);
      final first = page.next('save');
      page
        ..save('b')
        ..editing.sendNow()
        ..time.flushMicrotasks()
        ..nothingMoreSent()
        ..answer(first, _at(7, 'ba'));

      expect(page.next('save').layout, _of('b'));
    });

    testPage('with nothing that waits sends nothing', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..editing.sendNow()
        ..wait(5000)
        ..nothingMoreSent();
    });
  });

  group('leaving the page', () {
    testPage('sends what waits at once, and says so once it is in', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('b');
      final left = page.close();
      final sent = page.next('save');
      expect(sent.layout, _of('b'));
      expect(left, isEmpty);

      page.answer(sent, _at(7, 'b'));
      expect(left, [true]);
      expect(page.time.pendingTimers, isEmpty);
    });

    testPage('does not wait for the time between two requests either', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000)
        ..answer(page.next('save'), _at(7, 'ba'))
        ..save('b');
      final left = page.close();
      page.answer(page.next('save'), _at(9, 'b'));

      expect(left, [true]);
      expect(page.time.pendingTimers, isEmpty);
    });

    testPage('with nothing saved is no', (page) {
      page.open(held: _at(4, 'ab'));

      expect(page.close(), [false]);
      page.nothingMoreSent();
    });

    testPage('with everything in already is yes', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('b')
        ..wait(1000)
        ..answer(page.next('save'), _at(7, 'b'));

      expect(page.close(), [true]);
      page.nothingMoreSent();
      expect(page.time.pendingTimers, isEmpty);
    });

    testPage('waits for the request that is out, then sends what waits', (
      page,
    ) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('ba')
        ..wait(1000);
      final first = page.next('save');
      page.save('b');
      final left = page.close();
      page
        ..nothingMoreSent()
        ..answer(first, _at(7, 'ba'));
      final second = page.next('save');
      expect((second.layout, second.baseVersion), (_of('b'), 7));
      expect(left, isEmpty);

      page.answer(second, _at(9, 'b'));
      expect(left, [true]);
      expect(page.time.pendingTimers, isEmpty);
    });

    for (final (why, error, mayBeIn) in [
      ('is refused is no save', _refused, false),
      ('has no answer may be in', _noAnswer, true),
    ]) {
      testPage('a last save that $why, and no failure of it', (page) {
        page
          ..open(held: _at(4, 'ab'))
          ..save('b');
        final left = page.close();
        page.fail(page.next('save'), error);

        expect(left, [mayBeIn]);
        page.nothingMoreSent();
        expect(page.time.pendingTimers, isEmpty);
      });
    }

    testPage('twice is once', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..save('b');
      final left = [page.close(), page.close()];
      page.answer(page.next('save'), _at(7, 'b'));

      expect(left, [
        [true],
        [true],
      ]);
      // And once it is over.
      expect(page.close(), [true]);
      page.nothingMoreSent();
    });

    testPage('does not wait for a read', (page) {
      page.listen();
      expect(page.close(), [false]);

      // Nobody is there to hear it.
      page.answer(page.next('read'), _at(4, 'ab'));
    });

    testPage('a save after it fails, and is not sent', (page) {
      page
        ..open(held: _at(4, 'ab'))
        ..close();

      expect(
        page.editing.save(_of('b'), adoption: 0),
        throwsA(isA<StateError>()),
      );
      page
        ..wait(60000)
        ..nothingMoreSent();
    });
  });

  group("a session that may be another user's", () {
    testPage(
      'reads nothing, and the page offers to try again',
      (page) {
        page
          ..listen()
          ..nothingMoreSent();
        expect(page.heard, [isA<StateError>()]);
      },
      confirmSession: () async => false,
    );

    test('sends nothing, and the page goes back', () {
      var theirs = false;
      fakeAsync((time) {
        final page = _Page(time, confirmSession: () async => !theirs)
          ..open(held: _at(4, 'ab'))
          ..save('b');
        theirs = true;
        page
          ..heard.clear()
          ..wait(1000)
          ..nothingMoreSent();

        expect(page.heard, [_known('ab', adoption: 1), 'failed']);
      });
    });
  });
}
