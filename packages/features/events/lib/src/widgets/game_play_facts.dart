import 'package:events/l10n/events_localizations.dart';
import 'package:game_filters/game_filters.dart';
import 'package:models/domain.dart';

/// [game]'s players and play time on one line, as Home's quick look words
/// them (#707, #1280), or null when neither is known: "2–4 players · Play
/// time 30–60 min", and "Play time up to 2 hr" where only the longest time
/// is known. Spoken with a pause in place of the separator, and with the
/// play time's words in full.
GameFact? playFactsLine(
  EventsLocalizations l10n,
  GameFiltersLocalizations filters,
  OfferedGame game,
) {
  final players = playersFact(filters, game.minPlayers, game.maxPlayers);
  final time = playTimeRangeFact(filters, game.minPlayTime, game.maxPlayTime);
  final facts = [
    ?players,
    if (time != null)
      (
        // "Up to 2 hr" is written to stand alone; after the label it takes
        // its own string, so it doesn't read as "Play time Up to 2 hr".
        shown: switch ((game.minPlayTime, game.maxPlayTime)) {
          (null, final int max) => l10n.eventsQuickLookPlayTimeUpTo(
            durationFact(filters, max).shown,
          ),
          _ => l10n.eventsQuickLookPlayTime(time.shown),
        },
        spoken: l10n.eventsQuickLookPlayTimeSpoken(time.spoken),
      ),
  ];
  if (facts.isEmpty) return null;
  return (
    shown: facts.map((fact) => fact.shown).join(l10n.eventsDetailSeparator),
    spoken: facts
        .map((fact) => fact.spoken)
        .join(l10n.eventsDetailSpokenSeparator),
  );
}
