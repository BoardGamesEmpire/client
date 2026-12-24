import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/create/event_create_controls.dart';
import 'package:events/src/create/event_create_parts.dart';
import 'package:events/src/create/event_policy_labels.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The chat settings' controls under [EventCreateControls]' names (#1179):
/// whether the event has a chat, who reads it, who posts in it and whether
/// spectators post, each at the server's own default.
///
/// Who posts follows who reads. Narrowing who reads past who posts sets who
/// posts to match, the moment it changes, as the server refuses the pair
/// otherwise. [ChatPostControl.matchedRead] says the form did that.
Map<String, AbstractControl<dynamic>> buildEventChatControls() {
  final read = ChoiceControl<EventChatAccess>(
    value: EventChatAccess.allAttendees,
  );
  final post = ChatPostControl(value: EventChatAccess.allAttendees);

  read.onChange = () {
    final level = read.value;
    final wider = level != null && (post.value?.isWiderThan(level) ?? false);
    if (wider) post.value = level;
    // After the change above, which counts as one to who posts.
    post.matchedRead = wider;
  };
  post.onChange = () => post.matchedRead = false;

  return {
    EventCreateControls.chatEnabled: FormControl<bool>(value: true),
    EventCreateControls.chatRead: read,
    EventCreateControls.chatPost: post,
    EventCreateControls.chatSpectators: FormControl<bool>(value: false),
  };
}

/// Who posts in the event's chat.
class ChatPostControl extends ChoiceControl<EventChatAccess> {
  ChatPostControl({super.value});

  /// Whether the form set the level itself, to match a narrower one for
  /// reading, and nothing has changed either since.
  bool matchedRead = false;
}

/// [rules] with what [form]'s chat controls hold, or as it is for a form
/// with none, as the edit form of a server without event chat has.
EventPolicyDraft withChatRules(FormGroup form, EventPolicyDraft rules) {
  if (!form.contains(EventCreateControls.chatEnabled)) return rules;
  return rules.copyWith(
    chatEnabled: controlOf<bool>(form, EventCreateControls.chatEnabled).value,
    chatReadAccess: controlOf<EventChatAccess>(
      form,
      EventCreateControls.chatRead,
    ).value,
    chatPostAccess: controlOf<EventChatAccess>(
      form,
      EventCreateControls.chatPost,
    ).value,
    chatSpectatorsMayPost: controlOf<bool>(
      form,
      EventCreateControls.chatSpectators,
    ).value,
  );
}

/// [rules] with each chat setting at the server's own default left out, for a
/// create. The two levels go together or not at all, since the server
/// compares what is sent over its defaults.
EventPolicyDraft withoutChatDefaults(EventPolicyDraft rules) {
  final defaultLevels =
      rules.chatReadAccess == EventChatAccess.allAttendees &&
      rules.chatPostAccess == EventChatAccess.allAttendees;
  return rules.copyWith(
    chatEnabled: rules.chatEnabled == false ? false : null,
    chatReadAccess: defaultLevels ? null : rules.chatReadAccess,
    chatPostAccess: defaultLevels ? null : rules.chatPostAccess,
    chatSpectatorsMayPost: rules.chatSpectatorsMayPost == true ? true : null,
  );
}

/// *Event chat*, within the rules (#1179): whether people can chat about the
/// event, and while they can, who reads, who posts and whether spectators do.
///
/// It edits the controls [buildEventChatControls] built. Turning the chat off
/// hides the rest, which keep their values.
///
/// Who posts offers no level wider than who reads. A change the form made to
/// who posts is said under it, live, as the pick that caused it was made on
/// the other menu.
class EventChatRules extends StatelessWidget {
  const EventChatRules({required this.form, required this.readOnly, super.key});

  /// Key on the switch's row for the chat itself.
  static const Key enabledKey = Key('event_create.chat_enabled');
  static const Key readKey = Key('event_create.chat_read');
  static const Key postKey = Key('event_create.chat_post');

  /// Key on the spectators switch's row.
  static const Key spectatorsKey = Key('event_create.chat_spectators');

  final FormGroup form;

  /// Whether nothing here takes an edit.
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const BgeGap.lg(),
        BgeHeading(l10n.eventChatSettingsTitle, headingLevel: 3),
        const BgeGap.sm(),
        _ChatSwitch(
          switchKey: enabledKey,
          controlName: EventCreateControls.chatEnabled,
          label: l10n.eventChatSettingsEnabled,
          readOnly: readOnly,
        ),
        ReactiveValueListenableBuilder<bool>(
          formControl: form.control(
            EventCreateControls.chatEnabled,
          ) as FormControl<bool>,
          builder: (context, control, _) => control.value ?? false
              ? _ChatAccess(form: form, readOnly: readOnly)
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// Who reads and posts, and whether spectators post, while the chat is on.
class _ChatAccess extends StatelessWidget {
  const _ChatAccess({required this.form, required this.readOnly});

  final FormGroup form;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final read = form.control(
      EventCreateControls.chatRead,
    ) as FormControl<EventChatAccess>;
    final post = form.control(EventCreateControls.chatPost) as ChatPostControl;
    final refusals = {
      EventCreateErrors.chatPostWider: (Object _) =>
          l10n.eventChatSettingsPostWider,
    };

    List<BgeDropdownItem<EventChatAccess>> levels(EventChatAccess? widest) =>
        eventCreateMenuItems(
          EventChatAccess.values.where(
            (level) => widest == null || !level.isWiderThan(widest),
          ),
          (level) => chatAccessLabel(l10n, level),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const BgeGap.md(),
        EventCreateMenu<EventChatAccess>(
          key: EventChatRules.readKey,
          formControl: read,
          label: l10n.eventChatSettingsRead,
          items: levels(null),
          readOnly: readOnly,
          validationMessages: refusals,
        ),
        const BgeGap.sm(),
        // There from the start, so it isn't announced.
        BgeNoteText(l10n.eventChatSettingsStaffNote, live: false),
        ReactiveValueListenableBuilder<EventChatAccess>(
          formControl: read,
          builder: (context, _, _) =>
              ReactiveValueListenableBuilder<EventChatAccess>(
                formControl: post,
                builder: (context, _, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const BgeGap.md(),
                    EventCreateMenu<EventChatAccess>(
                      key: EventChatRules.postKey,
                      formControl: post,
                      label: l10n.eventChatSettingsPost,
                      items: levels(read.value),
                      readOnly: readOnly,
                      validationMessages: refusals,
                    ),
                    // By status: a refusal sets an error on an unchanged
                    // value.
                    ReactiveStatusListenableBuilder(
                      formControl: post,
                      builder: (context, _, _) =>
                          post.matchedRead &&
                              !post.hasError(EventCreateErrors.chatPostWider)
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const BgeGap.sm(),
                                BgeNoteText(l10n.eventChatSettingsPostMatched),
                              ],
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
        ),
        const BgeGap.md(),
        _ChatSwitch(
          switchKey: EventChatRules.spectatorsKey,
          controlName: EventCreateControls.chatSpectators,
          label: l10n.eventChatSettingsSpectators,
          readOnly: readOnly,
        ),
      ],
    );
  }
}

/// One of the chat's switches, inset so its focus ring clears the rules'
/// clip, as the members-invite switch is.
class _ChatSwitch extends StatelessWidget {
  const _ChatSwitch({
    required this.switchKey,
    required this.controlName,
    required this.label,
    required this.readOnly,
  });

  final Key switchKey;
  final String controlName;
  final String label;
  final bool readOnly;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: BgeTokens.of(context).focusOutlineWidth,
    ),
    child: BgeSwitchField(
      switchKey: switchKey,
      formControlName: controlName,
      label: label,
      readOnly: readOnly,
    ),
  );
}
