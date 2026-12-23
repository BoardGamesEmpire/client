import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';

/// Has the mock [repository] take every event a read caches, and answer
/// `getEvent` with the last one, as the real cache does. A detail read asks
/// for it back, to see whether the dates' rules it carried are held (#1359).
///
/// It writes nothing to the `watchEvent` stream: a test says when the cache
/// answers there. Register fallbacks for `EventSnapshot` and
/// `EventAccessSource` first.
void holdsWhatItCaches(EventRepository repository) {
  EventSnapshot? held;
  when(
    () => repository.cacheEvent(
      any(),
      source: any(named: 'source'),
      ticket: any(named: 'ticket'),
    ),
  ).thenAnswer((call) async {
    held = call.positionalArguments.single as EventSnapshot;
    return true;
  });
  when(() => repository.getEvent(any())).thenAnswer((_) async => held);
}
