import 'package:app_shell/src/home/sync/home_layout_hydrator.dart';
import 'package:hydration/hydration.dart';

/// What the read of the user's home layout is doing (#1371). Home reads it to
/// tell a server that hasn't answered yet from one that won't.
///
/// That a read landed is not that its layout has been heard from the store:
/// the store's own word of it follows, with `HomeLayouts.everRead`.
///
/// It is also the key a session scope registers and a screen resolves the
/// status by.
final class HomeLayoutHydrationStatus
    extends HydrationStatus<HomeLayoutHydrateOutcome> {
  /// [now] defaults to the device clock; see [HydrationStatus].
  HomeLayoutHydrationStatus({super.now})
    : super(
        landed: (outcome) => switch (outcome) {
          HomeLayoutHydrateOutcome.stored => true,
          HomeLayoutHydrateOutcome.failed => false,
        },
      );
}
