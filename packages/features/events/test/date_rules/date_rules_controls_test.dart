import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';

import '../support/event_list_items.dart';

/// The controls and the diff of a date's own rules (#1010).
void main() {
  EventOccurrencePolicy date({
    GameAdditionMode? mode,
    VoteThresholdType? thresholdType,
    int? thresholdValue,
    VoteQuorumType? quorumType,
    int? quorumValue,
    int? window,
  }) => occurrencePolicyOn('o1').copyWith(
    gameAdditionMode: mode,
    voteThresholdType: thresholdType,
    voteThresholdValue: thresholdValue,
    voteQuorumType: quorumType,
    voteQuorumValue: quorumValue,
    votingWindowHours: window,
  );

  /// [original] as the form opened with it, then changed by [change].
  EventOccurrencePolicyUpdate update(
    EventOccurrencePolicy? original, {
    void Function(FormGroup form)? change,
    Set<DateRuleField> resend = const {},
  }) {
    final form = buildDateRulesForm(original);
    change?.call(form);
    return dateRulesUpdateOf(original, dateRulesOf(form), resend: resend);
  }

  void set(FormGroup form, String name, Object? value) =>
      form.control(name).value = value;

  group('dateRulesUpdateOf', () {
    test('an untouched form sends nothing', () {
      final p = date(
        mode: GameAdditionMode.requiresVote,
        thresholdType: VoteThresholdType.supermajority,
        thresholdValue: 70,
        quorumType: VoteQuorumType.fixedCount,
        quorumValue: 4,
        window: 12,
      );

      expect(update(p).isEmpty, isTrue);
      expect(update(null).isEmpty, isTrue);
      expect(update(date()).isEmpty, isTrue);
    });

    test('setting a mode sends it alone', () {
      final sent = update(
        date(window: 12),
        change: (form) => set(
          form,
          DateRulesControls.gameAdditionMode,
          GameAdditionMode.hostOnly,
        ),
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(
          gameAdditionMode: GameAdditionMode.hostOnly,
        ),
      );
    });

    test('going back to the event\u{2019}s mode sends its clear', () {
      final sent = update(
        date(mode: GameAdditionMode.hostOnly),
        change: (form) => set(form, DateRulesControls.gameAdditionMode, null),
      );

      expect(sent, EventOccurrencePolicyUpdate(clearGameAdditionMode: true));
    });

    test('clearing a type clears its number', () {
      final p = date(
        thresholdType: VoteThresholdType.supermajority,
        thresholdValue: 70,
        quorumType: VoteQuorumType.percentOfAttendees,
        quorumValue: 40,
      );

      final sent = update(
        p,
        change: (form) {
          set(form, DateRulesControls.voteThresholdType, null);
          set(form, DateRulesControls.voteQuorumType, null);
        },
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(
          clearVoteThresholdType: true,
          clearVoteThresholdValue: true,
          clearVoteQuorumType: true,
          clearVoteQuorumValue: true,
        ),
      );
    });

    test('a type change carries its number', () {
      final sent = update(
        date(
          thresholdType: VoteThresholdType.supermajority,
          thresholdValue: 70,
        ),
        change: (form) {
          set(
            form,
            DateRulesControls.voteThresholdType,
            VoteThresholdType.fixedCount,
          );
          set(form, DateRulesControls.voteThresholdValue, '70');
        },
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(
          voteThresholdType: VoteThresholdType.fixedCount,
          voteThresholdValue: 70,
        ),
      );
    });

    test('a type set over the event\u{2019}s sends its number too', () {
      final sent = update(
        date(window: 5),
        change: (form) {
          set(
            form,
            DateRulesControls.voteQuorumType,
            VoteQuorumType.percentOfAttendees,
          );
          set(form, DateRulesControls.voteQuorumValue, '50');
        },
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(
          voteQuorumType: VoteQuorumType.percentOfAttendees,
          voteQuorumValue: 50,
        ),
      );
    });

    test('a number changed under the same type is sent alone', () {
      final sent = update(
        date(
          thresholdType: VoteThresholdType.supermajority,
          thresholdValue: 70,
        ),
        change: (form) => set(form, DateRulesControls.voteThresholdValue, '80'),
      );

      expect(sent.voteThresholdValue, 80);
      expect(sent.voteThresholdType, isNull);
    });

    test('a type that takes no number clears the old one', () {
      final sent = update(
        date(thresholdType: VoteThresholdType.fixedCount, thresholdValue: 3),
        change: (form) => set(
          form,
          DateRulesControls.voteThresholdType,
          VoteThresholdType.simpleMajority,
        ),
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(
          voteThresholdType: VoteThresholdType.simpleMajority,
          clearVoteThresholdValue: true,
        ),
      );
    });

    test('a type that takes no number sends no clear without an old one', () {
      final sent = update(
        date(),
        change: (form) => set(
          form,
          DateRulesControls.voteQuorumType,
          VoteQuorumType.none,
        ),
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(voteQuorumType: VoteQuorumType.none),
      );
    });

    group('a number the date sets under the event\u{2019}s type', () {
      test('an untouched form sends nothing for it', () {
        expect(update(date(quorumValue: 4)).isEmpty, isTrue);
        expect(
          update(
            date(thresholdType: VoteThresholdType.unanimous, thresholdValue: 3),
          ).isEmpty,
          isTrue,
        );
      });

      test('saving something else leaves it as it is', () {
        final sent = update(
          date(quorumValue: 4),
          change: (form) => set(form, DateRulesControls.votingWindowHours, '6'),
        );

        expect(sent, EventOccurrencePolicyUpdate(votingWindowHours: 6));
      });

      test('a resend sends what the field holds', () {
        final resend = {DateRuleField.voteQuorumValue};

        expect(
          update(date(quorumValue: 4), resend: resend),
          EventOccurrencePolicyUpdate(voteQuorumValue: 4),
        );
        expect(
          update(
            date(quorumValue: 4),
            resend: resend,
            change: (form) => set(form, DateRulesControls.voteQuorumValue, ''),
          ),
          EventOccurrencePolicyUpdate(clearVoteQuorumValue: true),
        );
      });

      test('changed, it is sent alone; emptied, it is cleared', () {
        final p = date(quorumValue: 4, thresholdValue: 3);

        expect(
          update(
            p,
            change: (form) => set(form, DateRulesControls.voteQuorumValue, '7'),
          ),
          EventOccurrencePolicyUpdate(voteQuorumValue: 7),
        );
        expect(
          update(
            p,
            change: (form) =>
                set(form, DateRulesControls.voteThresholdValue, ''),
          ),
          EventOccurrencePolicyUpdate(clearVoteThresholdValue: true),
        );
      });

      test('is checked against the event\u{2019}s range only once changed', () {
        // 4 is no share from 51, which the event's type now takes.
        final form = buildDateRulesForm(
          date(thresholdValue: 4),
          event: (
            gameAdditionMode: GameAdditionMode.requiresVote,
            voteThresholdType: VoteThresholdType.supermajority,
            voteThresholdValue: 66,
            voteQuorumType: VoteQuorumType.none,
            voteQuorumValue: null,
            votingWindowHours: null,
            voteEligibility: VoteEligibility.values.first,
            interestedWeight: InterestedWeight.values.first,
          ),
        );

        expect(form.valid, isTrue);
        set(form, DateRulesControls.voteThresholdValue, '5');
        expect(form.valid, isFalse);
        set(form, DateRulesControls.voteThresholdValue, '70');
        expect(form.valid, isTrue);
        set(form, DateRulesControls.voteThresholdValue, '');
        expect(form.valid, isTrue);
        // A type that takes no number still takes no nonsense.
        set(form, DateRulesControls.voteQuorumValue, 'x');
        expect(form.valid, isFalse);
      });

      test('changed, then hidden with the vote, is put back', () {
        final p = date(quorumValue: 4);
        final form = buildDateRulesForm(p);

        set(form, DateRulesControls.voteQuorumValue, '9');
        showDateRulesVoting(form, p, voting: false);

        expect(dateRulesUpdateOf(p, dateRulesOf(form)).isEmpty, isTrue);
      });

      test('a type chosen over it sends the type with its number', () {
        final sent = update(
          date(quorumValue: 4),
          change: (form) => set(
            form,
            DateRulesControls.voteQuorumType,
            VoteQuorumType.none,
          ),
        );

        expect(
          sent,
          EventOccurrencePolicyUpdate(
            voteQuorumType: VoteQuorumType.none,
            clearVoteQuorumValue: true,
          ),
        );
      });
    });

    group('a type the date sets with the event\u{2019}s number', () {
      EventOccurrencePolicy p() =>
          date(thresholdType: VoteThresholdType.supermajority);

      test('opens valid and empty, and sends nothing untouched', () {
        final form = buildDateRulesForm(p());

        expect(
          form.control(DateRulesControls.voteThresholdValue).value,
          isNull,
        );
        expect(form.valid, isTrue);
        expect(update(p()).isEmpty, isTrue);
      });

      test('a number typed is sent alone', () {
        final sent = update(
          p(),
          change: (form) =>
              set(form, DateRulesControls.voteThresholdValue, '80'),
        );

        expect(sent, EventOccurrencePolicyUpdate(voteThresholdValue: 80));
      });

      test('a number typed is still checked', () {
        final form = buildDateRulesForm(p());
        set(form, DateRulesControls.voteThresholdValue, '40');

        expect(form.valid, isFalse);
      });

      test('another type takes a number of its own', () {
        final form = buildDateRulesForm(p());
        set(
          form,
          DateRulesControls.voteThresholdType,
          VoteThresholdType.fixedCount,
        );
        set(form, DateRulesControls.voteThresholdValue, '');

        expect(form.valid, isFalse);
      });
    });

    test('emptying the window clears it', () {
      final sent = update(
        date(window: 12),
        change: (form) => set(form, DateRulesControls.votingWindowHours, ''),
      );

      expect(sent, EventOccurrencePolicyUpdate(clearVotingWindowHours: true));
    });

    test('a window typed is sent', () {
      final sent = update(
        null,
        change: (form) => set(form, DateRulesControls.votingWindowHours, '6'),
      );

      expect(sent, EventOccurrencePolicyUpdate(votingWindowHours: 6));
    });

    test('a date that was never read is diffed as all the event\u{2019}s', () {
      final sent = update(
        null,
        change: (form) => set(
          form,
          DateRulesControls.gameAdditionMode,
          GameAdditionMode.direct,
        ),
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(gameAdditionMode: GameAdditionMode.direct),
      );
    });

    test('resend sends an unchanged field', () {
      final p = date(
        mode: GameAdditionMode.hostOnly,
        thresholdType: VoteThresholdType.fixedCount,
        thresholdValue: 3,
        window: 12,
      );

      final sent = update(
        p,
        resend: {
          DateRuleField.gameAdditionMode,
          DateRuleField.voteThresholdValue,
          DateRuleField.votingWindowHours,
        },
      );

      expect(sent.gameAdditionMode, GameAdditionMode.hostOnly);
      expect(sent.voteThresholdValue, 3);
      expect(sent.votingWindowHours, 12);
      expect(sent.voteThresholdType, isNull);
    });

    test('resend sends the clear of a field the draft leaves empty', () {
      final sent = update(
        date(),
        resend: {
          DateRuleField.gameAdditionMode,
          DateRuleField.votingWindowHours,
        },
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(
          clearGameAdditionMode: true,
          clearVotingWindowHours: true,
        ),
      );
    });

    test('a type this app does not know is kept, shown as none, and left '
        'alone', () {
      final p = date(thresholdType: VoteThresholdType.unknown);
      final form = buildDateRulesForm(p);

      // Kept as unknown, which no menu item matches: the draft tells it
      // from the event's (null).
      expect(
        form.control(DateRulesControls.voteThresholdType).value,
        VoteThresholdType.unknown,
      );
      expect(update(p).isEmpty, isTrue);
    });

    test('a number emptied after a lost answer is cleared, under the '
        'date\u{2019}s own type', () {
      final sent = update(
        date(thresholdType: VoteThresholdType.supermajority),
        resend: {DateRuleField.voteThresholdValue},
      );

      expect(
        sent,
        EventOccurrencePolicyUpdate(clearVoteThresholdValue: true),
      );
    });

    test('a mode this app does not know is left alone until the event\u{2019}s '
        'is chosen', () {
      final p = date(mode: GameAdditionMode.unknown);

      expect(update(p).isEmpty, isTrue);
      expect(
        update(
          p,
          change: (form) => set(form, DateRulesControls.gameAdditionMode, null),
        ),
        EventOccurrencePolicyUpdate(clearGameAdditionMode: true),
      );
    });

    group('a type this app does not know, with a number', () {
      final threshold = date(
        thresholdType: VoteThresholdType.unknown,
        thresholdValue: 5,
      );
      final quorum = date(quorumType: VoteQuorumType.unknown, quorumValue: 5);

      test('an untouched form sends nothing for it', () {
        expect(update(threshold).isEmpty, isTrue);
        expect(update(quorum).isEmpty, isTrue);
        expect(
          update(
            date(
              thresholdType: VoteThresholdType.unknown,
              thresholdValue: 5,
              quorumType: VoteQuorumType.unknown,
              quorumValue: 6,
            ),
          ).isEmpty,
          isTrue,
        );
      });

      test('saving something else leaves its number as it is', () {
        for (final p in [threshold, quorum]) {
          final sent = update(
            p,
            change: (form) =>
                set(form, DateRulesControls.votingWindowHours, '6'),
          );

          expect(sent, EventOccurrencePolicyUpdate(votingWindowHours: 6));
        }
      });

      test('a resend leaves it alone too', () {
        final sent = update(
          threshold,
          resend: {
            DateRuleField.voteThresholdType,
            DateRuleField.voteThresholdValue,
          },
        );

        expect(sent.isEmpty, isTrue);
      });

      test('choosing the event\u{2019}s clears the type and its number', () {
        expect(
          update(
            threshold,
            change: (form) =>
                set(form, DateRulesControls.voteThresholdType, null),
          ),
          EventOccurrencePolicyUpdate(
            clearVoteThresholdType: true,
            clearVoteThresholdValue: true,
          ),
        );
        expect(
          update(
            quorum,
            change: (form) => set(form, DateRulesControls.voteQuorumType, null),
          ),
          EventOccurrencePolicyUpdate(
            clearVoteQuorumType: true,
            clearVoteQuorumValue: true,
          ),
        );
      });

      test('choosing a known type sends it, with its number', () {
        expect(
          update(
            threshold,
            change: (form) => set(
              form,
              DateRulesControls.voteThresholdType,
              VoteThresholdType.supermajority,
            ),
          ),
          EventOccurrencePolicyUpdate(
            voteThresholdType: VoteThresholdType.supermajority,
            voteThresholdValue: 66,
          ),
        );
        expect(
          update(
            quorum,
            change: (form) => set(
              form,
              DateRulesControls.voteQuorumType,
              VoteQuorumType.none,
            ),
          ),
          EventOccurrencePolicyUpdate(
            voteQuorumType: VoteQuorumType.none,
            clearVoteQuorumValue: true,
          ),
        );
      });

      test('the form stays valid, with no number to check', () {
        expect(buildDateRulesForm(threshold).valid, isTrue);
        expect(buildDateRulesForm(quorum).valid, isTrue);
      });
    });
  });

  group('dateRulesOf', () {
    test('reads a number only where its type takes one', () {
      final form = buildDateRulesForm(null);
      set(
        form,
        DateRulesControls.voteThresholdType,
        VoteThresholdType.simpleMajority,
      );
      set(form, DateRulesControls.voteThresholdValue, '70');

      expect(dateRulesOf(form).voteThresholdValue, isNull);
    });

    test('reads the window as a whole number', () {
      final form = buildDateRulesForm(null);
      set(form, DateRulesControls.votingWindowHours, ' 24 ');

      expect(dateRulesOf(form).votingWindowHours, 24);
    });
  });

  group('the form\u{2019}s numbers', () {
    test('opens with the date\u{2019}s overrides and empty elsewhere', () {
      final form = buildDateRulesForm(
        date(
          mode: GameAdditionMode.requiresVote,
          thresholdType: VoteThresholdType.fixedCount,
          thresholdValue: 3,
          window: 12,
        ),
      );

      expect(
        form.control(DateRulesControls.gameAdditionMode).value,
        GameAdditionMode.requiresVote,
      );
      expect(form.control(DateRulesControls.voteThresholdValue).value, '3');
      expect(form.control(DateRulesControls.votingWindowHours).value, '12');
      expect(form.control(DateRulesControls.voteQuorumType).value, isNull);
      expect(form.control(DateRulesControls.voteQuorumValue).value, isNull);
      expect(form.valid, isTrue);
    });

    test('a number is checked only while its type takes one', () {
      final form = buildDateRulesForm(null);

      set(
        form,
        DateRulesControls.voteThresholdType,
        VoteThresholdType.supermajority,
      );
      // The type starts its number at its default.
      expect(form.control(DateRulesControls.voteThresholdValue).value, '66');
      set(form, DateRulesControls.voteThresholdValue, '40');
      expect(
        form.control(DateRulesControls.voteThresholdValue).invalid,
        isTrue,
      );
      expect(form.valid, isFalse);

      set(
        form,
        DateRulesControls.voteThresholdType,
        VoteThresholdType.unanimous,
      );
      expect(form.valid, isTrue);

      set(form, DateRulesControls.voteThresholdType, null);
      expect(form.control(DateRulesControls.voteThresholdValue).value, isNull);
      expect(form.valid, isTrue);
    });

    test('the window takes a whole number of hours from 1', () {
      final form = buildDateRulesForm(null);

      set(form, DateRulesControls.votingWindowHours, '0');
      expect(form.valid, isFalse);
      set(form, DateRulesControls.votingWindowHours, 'x');
      expect(form.valid, isFalse);
      set(form, DateRulesControls.votingWindowHours, '');
      expect(form.valid, isTrue);
    });
  });

  group('the voting controls', () {
    test('leaving a vote puts the voting controls back as they opened', () {
      final p = date(
        thresholdType: VoteThresholdType.supermajority,
        thresholdValue: 70,
        window: 12,
      );
      final form = buildDateRulesForm(p);
      set(form, DateRulesControls.voteThresholdValue, 'x');
      set(form, DateRulesControls.votingWindowHours, '0');
      expect(form.valid, isFalse);

      showDateRulesVoting(form, p, voting: false);

      expect(form.valid, isTrue);
      expect(dateRulesUpdateOf(p, dateRulesOf(form)).isEmpty, isTrue);

      showDateRulesVoting(form, p, voting: true);
      expect(form.control(DateRulesControls.voteThresholdValue).value, '70');
      expect(form.control(DateRulesControls.votingWindowHours).value, '12');
    });
  });

  group('the voting controls and what the host cleared', () {
    test('leaving a vote keeps what was set to the event\u{2019}s', () {
      final p = date(
        mode: GameAdditionMode.requiresVote,
        thresholdType: VoteThresholdType.fixedCount,
        thresholdValue: 3,
        window: 12,
      );
      final form = buildDateRulesForm(p);
      set(form, DateRulesControls.votingWindowHours, '');
      set(form, DateRulesControls.voteThresholdType, null);
      // Then the mode goes to the event's, which doesn't vote.
      set(form, DateRulesControls.gameAdditionMode, null);

      showDateRulesVoting(form, p, voting: false);

      expect(
        dateRulesUpdateOf(p, dateRulesOf(form)),
        EventOccurrencePolicyUpdate(
          clearGameAdditionMode: true,
          clearVoteThresholdType: true,
          clearVoteThresholdValue: true,
          clearVotingWindowHours: true,
        ),
      );
    });

    test('a quorum set to the event\u{2019}s is kept too', () {
      final p = date(
        quorumType: VoteQuorumType.fixedCount,
        quorumValue: 4,
      );
      final form = buildDateRulesForm(p);
      set(form, DateRulesControls.voteQuorumType, null);

      showDateRulesVoting(form, p, voting: false);

      expect(
        dateRulesUpdateOf(p, dateRulesOf(form)),
        EventOccurrencePolicyUpdate(
          clearVoteQuorumType: true,
          clearVoteQuorumValue: true,
        ),
      );
    });

    test('a number typed and a window typed are still put back', () {
      final p = date(
        thresholdType: VoteThresholdType.fixedCount,
        thresholdValue: 3,
        window: 12,
      );
      final form = buildDateRulesForm(p);
      set(form, DateRulesControls.voteThresholdValue, '9');
      set(form, DateRulesControls.votingWindowHours, '30');

      showDateRulesVoting(form, p, voting: false);

      expect(dateRulesUpdateOf(p, dateRulesOf(form)).isEmpty, isTrue);
    });

    test('a type the host picked, over the event\u{2019}s, is put back', () {
      final p = date(window: 12);
      final form = buildDateRulesForm(p);
      set(
        form,
        DateRulesControls.voteThresholdType,
        VoteThresholdType.fixedCount,
      );

      showDateRulesVoting(form, p, voting: false);

      expect(
        form.control(DateRulesControls.voteThresholdType).value,
        isNull,
      );
      expect(dateRulesUpdateOf(p, dateRulesOf(form)).isEmpty, isTrue);
    });

    test('a type picked over a number of the date\u{2019}s own, then hidden, '
        'puts the number back', () {
      // Putting the type back to the event's empties its number, which is
      // no choice of the host's to clear the date's own.
      for (final (p, type, number, pick) in [
        (
          date(thresholdValue: 70),
          DateRulesControls.voteThresholdType,
          DateRulesControls.voteThresholdValue,
          VoteThresholdType.fixedCount as Object,
        ),
        (
          date(quorumValue: 4),
          DateRulesControls.voteQuorumType,
          DateRulesControls.voteQuorumValue,
          VoteQuorumType.fixedCount as Object,
        ),
      ]) {
        final form = buildDateRulesForm(p);
        set(form, type, pick);

        showDateRulesVoting(form, p, voting: false);

        expect(form.control(type).value, isNull);
        expect(form.control(number).value, isNot(anyOf(isNull, isEmpty)));
        expect(dateRulesUpdateOf(p, dateRulesOf(form)).isEmpty, isTrue);
      }
    });

    test(
      'a number of the date\u{2019}s own the host emptied stays cleared',
      () {
        final p = date(thresholdValue: 70);
        final form = buildDateRulesForm(p);
        set(form, DateRulesControls.voteThresholdValue, '');

        showDateRulesVoting(form, p, voting: false);

        expect(
          dateRulesUpdateOf(p, dateRulesOf(form)),
          EventOccurrencePolicyUpdate(clearVoteThresholdValue: true),
        );
      },
    );

    test('leaving a vote puts an unknown type back as it opened', () {
      final p = date(
        thresholdType: VoteThresholdType.unknown,
        thresholdValue: 5,
      );
      final form = buildDateRulesForm(p);
      set(
        form,
        DateRulesControls.voteThresholdType,
        VoteThresholdType.unanimous,
      );

      showDateRulesVoting(form, p, voting: false);

      expect(
        form.control(DateRulesControls.voteThresholdType).value,
        VoteThresholdType.unknown,
      );
      expect(dateRulesUpdateOf(p, dateRulesOf(form)).isEmpty, isTrue);
    });

    test('an unknown type set to the event\u{2019}s stays cleared', () {
      final p = date(
        thresholdType: VoteThresholdType.unknown,
        thresholdValue: 5,
      );
      final form = buildDateRulesForm(p);
      set(form, DateRulesControls.voteThresholdType, null);

      showDateRulesVoting(form, p, voting: false);

      expect(
        dateRulesUpdateOf(p, dateRulesOf(form)),
        EventOccurrencePolicyUpdate(
          clearVoteThresholdType: true,
          clearVoteThresholdValue: true,
        ),
      );
    });
  });

  group('ownRulesOf', () {
    test('names each rule the date sets', () {
      expect(ownRulesOf(date(quorumValue: 4)), {DateRule.voteQuorum});
      expect(ownRulesOf(date(mode: GameAdditionMode.direct)), {
        DateRule.gameAdditionMode,
      });
      expect(ownRulesOf(date(window: 6)), {DateRule.votingWindow});
      expect(
        ownRulesOf(
          date(thresholdType: VoteThresholdType.unanimous, thresholdValue: 1),
        ),
        {DateRule.voteThreshold},
      );
      expect(
        ownRulesOf(
          date(
            mode: GameAdditionMode.requiresVote,
            thresholdType: VoteThresholdType.unanimous,
            quorumType: VoteQuorumType.none,
            window: 6,
          ),
        ),
        DateRule.values.toSet(),
      );
    });

    test('names none for a date that sets none, or none read', () {
      expect(ownRulesOf(null), isEmpty);
      expect(ownRulesOf(date()), isEmpty);
    });

    test(
      'ignores a rule the date sets that this page doesn\u{2019}t offer',
      () {
        expect(
          ownRulesOf(date().copyWith(maxAttendees: 4, strictCapacity: true)),
          isEmpty,
        );
      },
    );
  });

  group('dateRuleFieldsSentBy', () {
    test('names each sent field, clears included', () {
      expect(
        dateRuleFieldsSentBy(
          EventOccurrencePolicyUpdate(
            gameAdditionMode: GameAdditionMode.direct,
            clearVoteThresholdType: true,
            voteThresholdValue: 3,
            clearVoteQuorumType: true,
            clearVoteQuorumValue: true,
            clearVotingWindowHours: true,
          ),
        ),
        {
          DateRuleField.gameAdditionMode,
          DateRuleField.voteThresholdType,
          DateRuleField.voteThresholdValue,
          DateRuleField.voteQuorumType,
          DateRuleField.voteQuorumValue,
          DateRuleField.votingWindowHours,
        },
      );
    });

    test('names none for an empty update', () {
      expect(dateRuleFieldsSentBy(EventOccurrencePolicyUpdate()), isEmpty);
    });
  });
}
