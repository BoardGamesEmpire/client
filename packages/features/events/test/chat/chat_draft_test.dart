import 'dart:math';

import 'package:events/src/chat/chat_draft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/fake_event_chat_server.dart';

ChatMessage _message(String body) => FakeEventChatServer().post(body);

ChatDraft _named(String name, {String userId = 'ana'}) =>
    const ChatDraft('@').withMention(at: 0, end: 1, userId: userId, name: name);

void main() {
  /// 'hi @Ada, hi @Bo'
  final draft = const ChatDraft('hi @a, hi @b')
      .withMention(at: 10, end: 12, userId: 'bo', name: 'Bo')
      .withMention(at: 3, end: 5, userId: 'ada', name: 'Ada');

  /// What [draft] shows for each mention, with whom it names.
  List<(String, String)> named(ChatDraft draft) => [
    for (final (:start, :end, :userId, name: _) in draft.mentions)
      (draft.text.substring(start, end), userId),
  ];

  test('a mention shows a name, and is sent as an id with it', () {
    expect(draft.text, 'hi @Ada, hi @Bo');
    expect(named(draft), [('@Ada', 'ada'), ('@Bo', 'bo')]);
    expect(draft.toBody(), r'hi <@ada\|Ada>, hi <@bo\|Bo>');
  });

  group('withText', () {
    test('keeps those before a change, and moves those after it', () {
      final typed = draft.withText('hi @Ada and Cy, hi @Bo');
      expect(named(typed), named(draft));
      expect(named(typed.withText('oh, ${typed.text}')), named(draft));
      expect(
        named(draft.withText('hi @Ada!, hi @Bo')),
        named(draft),
        reason: 'straight after one',
      );
      expect(
        named(draft.withText('hi x@Ada, hi @Bo')),
        named(draft),
        reason: 'straight before one',
      );
    });

    test('makes plain text of one the change touches', () {
      for (final next in [
        'hi @Ad, hi @Bo',
        'hi Ada, hi @Bo',
        'hi @Adxa, hi @Bo',
      ]) {
        final changed = draft.withText(next);
        expect(named(changed), [('@Bo', 'bo')], reason: next);
        expect(changed.toBody(), contains(r'<@bo\|Bo>'));
        expect(changed.toBody(), isNot(contains('<@ada')));
      }
      expect(draft.withText('').mentions, isEmpty);
      // Typed again by hand, it names nobody.
      expect(
        draft.withText('hi @Ad, hi @Bo').withText('hi @Ada, hi @Bo').mentions,
        hasLength(1),
      );
    });

    test('follows the caret where the text alone is unclear', () {
      final two = const ChatDraft('@ @')
          .withMention(at: 2, end: 3, userId: 'second', name: 'Ada')
          .withMention(at: 0, end: 1, userId: 'first', name: 'Ada');
      expect(two.text, '@Ada @Ada');
      expect(two.withText('@Ada', caret: 0).mentions.single.userId, 'second');
      expect(two.withText('@Ada', caret: 4).mentions.single.userId, 'first');
      expect(two.withText('@Ada', caret: 99).mentions, hasLength(1));
    });

    test('always leaves each mention on its own text', () {
      final random = Random(7);
      var draft = const ChatDraft('');
      var kept = 0;
      for (var step = 0; step < 5000; step++) {
        final from = random.nextInt(draft.text.length + 1);
        final to = min(draft.text.length, from + random.nextInt(4));
        if (random.nextInt(4) == 0) {
          draft = draft.withMention(
            at: from,
            end: to,
            userId: 'u${random.nextInt(3)}',
            name: ['Ada', 'A', 'Bo a'][random.nextInt(3)],
          );
        } else {
          final typed = ['', 'a', '@', 'Ad', ' '][random.nextInt(5)];
          final next = draft.text.replaceRange(from, to, typed);
          draft = draft.withText(
            next.length > 60 ? '' : next,
            caret: random.nextBool() ? from + typed.length : null,
          );
        }
        var last = 0;
        for (final (:start, :end, userId: _, :name) in draft.mentions) {
          expect(start, greaterThanOrEqualTo(last));
          expect(draft.text.substring(start, end), '@$name');
          last = end;
        }
        kept += draft.mentions.length;
      }
      expect(kept, greaterThan(1000));
    });
  });

  group('toBody', () {
    test('escapes the punctuation in a name', () {
      expect(_named('*Star*').toBody(), r'<@ana\|\*Star\*>');
      expect(_named(r'a_b\c[d]!').toBody(), r'<@ana\|a\_b\\c\[d\]\!>');
      expect(_named('Zoë 王').toBody(), r'<@ana\|Zoë 王>');
    });

    test('escapes the bar, which would end the cell of a table', () {
      const table = '| who |\n|---|\n| ';
      expect(
        const ChatDraft(table).followedBy(_named('Ada')).toBody(),
        '$table\n<@ana\\|Ada>',
      );
    });

    test('leaves out a name the server would not read', () {
      for (final name in [
        'ana@x.com',
        'http://x',
        'WWW.x.com',
        'a<b',
        'a>b',
        'a|b',
        'a`b',
        'a\nb',
        'a\rb',
        '   ',
        '',
        'a' * 101,
      ]) {
        expect(_named(name).toBody(), '<@ana>', reason: name);
      }
      expect(_named('a' * 100).toBody(), '<@ana\\|${'a' * 100}>');
      // Counted before it is escaped.
      expect(_named('*' * 100).toBody(), '<@ana\\|${r'\*' * 100}>');
    });

    test('writes a mention after a backslash as the text it shows', () {
      final draft = const ChatDraft(r'\@').withMention(
        at: 1,
        end: 2,
        userId: 'ana',
        name: '*St`ar*',
      );
      expect(draft.toBody(), r'\@\*St\`ar\*');
      expect(draft.people, 0);
    });

    test('writes a mention in code as the text it shows', () {
      ChatDraft around(String before, String after) =>
          ChatDraft(
            '$before@$after',
          ).withMention(
            at: before.length,
            end: before.length + 1,
            userId: 'ana',
            name: 'A`da',
          );

      for (final (before, after) in [
        ('`', '`'),
        ('``a` ', '``'),
        ('```\n', '\n```'),
        ('~~~\n', ''),
        ('> ```\n> ', ''),
        ('`one\ntwo ', '`'),
        (r'`\', '`'),
        ('~~~\r\n', ''),
        ('~~~\r', ''),
        ('`one\r\ntwo ', '`'),
        ('Plan:\r\n\r\n    ', ''),
        ('Plan:\n\n    ', ' brings snacks'),
        ('Plan:\n\n\t', ''),
        ('Plan:\n\n  \t', ''),
        ('Plan:\n\n    one\n    ', ''),
        ('# Plan\n    ', ''),
        ('Plan\n===\n    ', ''),
        ('>     ', ''),
        ('> Plan:\n>\n>     ', ''),
        ('>\t\t', ''),
        ('- one\n\n      ', ''),
        ('-     ', ''),
        ('1. one\n\n\t\t', ''),
        ('> - one\n>\n>       ', ''),
        ('- ```\n  ', ''),
        ('- one\n\n  ```\n  ', '\n  ```'),
        ('-\n\n\n    ', ''),
        ('    one\n12) two\n\n      ', ''),
        ('| a | b |\n|---|---|\n| `', '` | c |'),
        ('| a |\n|---|\n| ` \\| ', '` |'),
        ('| a | b |\n|---|\n| ` | ', ' ` |'),
        ('> | a |\n> |---|\n| ` | ', ' ` |'),
      ]) {
        expect(
          around(before, after).toBody(),
          '$before@A`da$after',
          reason: before,
        );
        expect(around(before, after).people, 0);
      }
      for (final (before, after) in [
        ('` ', ''),
        ('`a` ', ' `b`'),
        ('``` a', '` '),
        (r'\` ', '`'),
        ('`\n\n', '`'),
        ('`\r\n\r\n', '`'),
        ('`\r\r', '`'),
        ('~~~\r\n~~~\r\n', ''),
        ('| a |\r\n|---|\r\n| ` |\r\n| ', ' ` |'),
        ('- `\n- ', '`'),
        ('```\n```\n', ''),
        (r'\\', ''),
        ('Plan:\n    ', ''),
        ('Plan:\n\n   ', ''),
        ('- one\n\n    ', ' brings snacks'),
        ('1. one\n    ', ''),
        ('1. one\n\n   ', ''),
        ('> Plan:\n    ', ''),
        ('> - one\n>\n>   ', ''),
        ('- one\n  - two\n\n    ', ''),
        ('> ```\n', ''),
        ('- ```\n\n', ''),
        ('| a | b | c |\n| --- | --- | --- |\n| ` | ', ' | ` |'),
        ('| ` | ', ' | ` |\n|---|---|---|'),
        ('| a |\n|---|\n| ` |\n| ', ' ` |'),
        ('| a | b |\n|---|---|\n| ` \\\\| ', ' ` |'),
        ('a | b\n--- | ---  \n` | ', ' `'),
        ('intro `\n| a | b |\n|---|---|\n| ', ' ` | b |'),
        ('> | a | b |\n> |---|---|\n> | ` | ', ' ` |'),
        ('- | a | b |\n  |---|---|\n  | ` | ', ' ` |'),
      ]) {
        expect(
          around(before, after).toBody(),
          '$before<@ana>$after',
          reason: before,
        );
        expect(around(before, after).people, 1);
      }
    });

    test('counts a person once', () {
      final twice = _named('Ada').followedBy(_named('Ada'));
      expect(twice.mentions, hasLength(2));
      expect(twice.people, 1);
      expect(twice.followedBy(_named('Bo', userId: 'bo')).people, 2);
    });

    test('counts those typed as the server is sent them', () {
      for (final (text, people) in [
        (r'<@bo> <@cy|Cy> <@di\|Di>', 3),
        ('<@bo> <@bo|Bo>', 1),
        (r'`<@bo>` \<@cy>', 0),
        ('<@> <@b-o> <@bo|a<b>', 0),
      ]) {
        final typed = ChatDraft(text);
        expect(typed.people, people, reason: text);
        expect(typed.toBody(), text);
      }
      expect(const ChatDraft('<@ana>').followedBy(_named('Ada')).people, 1);
      expect(const ChatDraft('<@bo>').followedBy(_named('Ada')).people, 2);
    });
  });

  group('fromMessage', () {
    String nameOf(String id) => id == 'ana' ? '*Star*' : id;

    test('names the people in it, and sends them back', () {
      final draft = ChatDraft.fromMessage(
        _message('hi <@ana> and <@bo>'),
        nameOf,
      );
      expect(draft.text, 'hi @*Star* and @bo');
      expect(draft.toBody(), r'hi <@ana\|\*Star\*> and <@bo\|bo>');
    });

    test('leaves one in code, or escaped, alone', () {
      for (final body in [
        'type `<@ana>` to name someone',
        '```\n<@ana>\n```',
        r'\<@ana>',
        '~~~\n<@ana>',
        'Plan:\n\n    <@ana>',
        '> Plan:\n>\n>\t\t<@ana>',
        '- one\n\n      <@ana>',
      ]) {
        final draft = ChatDraft.fromMessage(_message(body), nameOf);
        expect(draft, ChatDraft(body));
        expect(draft.toBody(), body);
      }
      expect(
        ChatDraft.fromMessage(_message('`<@bo>` <@ana>'), nameOf).text,
        '`<@bo>` @*Star*',
      );
      expect(
        ChatDraft.fromMessage(_message('- one\n\n    <@ana>'), nameOf).text,
        '- one\n\n    @*Star*',
      );
    });
  });

  test('trims, and joins, with each mention on its text', () {
    final wide = const ChatDraft('')
        .followedBy(draft)
        .withText(
          '\n${draft.text}  ',
        );
    expect(named(wide.trimmed()), named(draft));
    expect(wide.trimmed().text, draft.text);

    final joined = draft.followedBy(draft);
    expect(joined.text, '${draft.text}\n${draft.text}');
    expect(named(joined), [...named(draft), ...named(draft)]);
  });

  test('prints no text', () {
    final draft = const ChatDraft(
      'SECRET @',
    ).withMention(at: 7, end: 8, userId: 'ana', name: 'SECRET');
    expect('$draft', isNot(contains('SECRET')));
    expect('$draft', contains('ana'));
  });
}
