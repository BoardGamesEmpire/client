/// Reusable, presentation-only widgets.
///
/// Convention for this package: widgets receive localized strings and state as
/// parameters — no localization delegates, no blocs, no repository types.
/// Wiring those is the consuming layer's job (`app_shell` for shell chrome,
/// feature packages for their screens).
///
/// Everything here is justified by duplication that already existed, and the
/// migration is complete rather than aspirational — `BgePage` is used by
/// every page-shaped screen, at 71 call sites in `lib/`, `BgeSubmitButton` by
/// all 6 submit controls,
/// `BgeTextField` by every form field in 29 files (#165), `BgeDropdownField`
/// by all 4 form menus (#649), `BgeErrorState` by every whole-surface retry
/// view, at 32 call sites in `lib/` (#102), `BgeFormActions` by every form
/// that shows a submit's failure, at 16 call sites in `lib/` (#211),
/// `rejectSubmit` by the forms that refuse a submit, at 23 call sites in
/// `lib/` (#230),
/// `ReadAgainWhenUncovered` by all 3 screens that read the
/// server again when uncovered (#41, #455), `BgeKeyedSliverList` by the
/// nine row lists #549 covers and the lists built since, at 16 call sites in
/// `lib/`, `BgeShelf` by the home page's game sections and
/// its events (#615, #669), `BgeFocusRing` by the game covers and the event
/// cards on them (#669), `BgePointerFocus` by those covers, which take focus
/// from a tap (#707), and by every `BgeRowFocusRing`, whose rows take focus
/// from a tap only with `focusOnTap` (#709, #758), `BgeRowFocusRing` by
/// every tappable `ListTile` and selection tile outside `packages/ui`, 45
/// call sites (#758),
/// `BgeCoverTile` by
/// the home shelves' covers and the Games and Collection grids' tiles (#707,
/// #710), `BgeKeyedSliverGrid`,
/// `bgeCoverGridDelegate`, `BgeLayoutToggle` and `BgeRememberedLayout` by
/// those two grids and their list or thumbnails choice (#710),
/// `BgeUnfoldingCoverGrid` by the same two grids, which open a base game's
/// expansions under its row (#711),
/// `BgeFocusHandoffScope` and `BgeFocusHandoff` by the Games and Collection
/// lists and grids and your profile's collection section, whose games change
/// form (#769, #711, #1477),
/// `handFocusOnAfterFrame` and `focusAndShow` by the 16 post-frame hand-offs
/// and 6 direct ones of the admin dashboard, the staff households list,
/// the household list, detail and invite list, the DataGateway list, detail
/// and worklist, the notifications list and row, and the catalog's search
/// (#745, #741),
/// `keepFocusShownAfterFrame` by `BgeFormActions`, the profile form, the name
/// page and the settings groups, whose notices arrive above a focused Save
/// (#741, #1478),
/// `BgeBusyInView` by `BgeSubmitButton`, `BgeErrorState` and the API key
/// forms' button, which grow as their busy label wraps (#1395),
/// `nodeTakesFocus` by the hand-offs that pick among controls that may have
/// gone, at 8 call sites in `lib/`, and `nodeIsBuilt` by those that ask only
/// whether a control is still in its place, at 7, one of them in
/// `BgeOutcomeFocus` (#1170),
/// `BgeOutcomeFocus` by the 8 surfaces whose rows' actions ask nothing: the
/// sent invites, the invite inbox, a household's and an event's invites,
/// Recently deleted, Friends, Find people and a person's profile (#741,
/// #1170),
/// `BgeFocusNodeRegistry` by the 7 screens that hand focus on from a row that
/// goes, at 9 constructor calls in `lib/`, all outside this package: the
/// admin dashboard, the staff households list, a household's roster, its
/// excluded games, Recently deleted, the DataGateway list and its language
/// worklist (#875),
/// `BgeOpenedRowWatch` by the 11 lists whose rows open a route that can take
/// the row away: the admin dashboard, the staff households list, the
/// household list, the friends lists, a collection entry's copies, the invite
/// inbox, your profile's collection, households and events, another person's
/// households, and the stuck changes.
/// `rowsAround` by the admin dashboard, the staff
/// households list, the copies and your profile's three, for a row that goes
/// with focus in it (#1170),
/// `BgeHeadingAnchor` by the household list, the invite inbox and the
/// notifications page, whose headings the household screen asks for with
/// `handFocusToHeadingBeneath` as it leaves after a Leave or a Delete (#743),
/// `BgeRefreshBanner` by the 8 stale-data banners, on 4 lists, 2 detail
/// screens, the home events section and the catalog's from-cache screens and
/// quick look (#573, #607), `BgeRefreshButton` by the 3 lists with a Refresh
/// action: the household and collection lists, which a pull refreshes too,
/// and the API key list, which takes no pull, at 3 call sites in `lib/`
/// (#314, #717, #1028), `BgeInertButton` by buttons that keep focus while
/// they can do nothing, at 48 call sites in `lib/` (#607, #807),
/// `BgeExtendedFab` by all 7 extended floating buttons, which it rings
/// inside their edge on keyboard focus (#760) and whose label, a
/// `BgeFabLabel`, it keeps on screen at large text (#50), `replaceSnackBar`
/// by every SnackBar, at 8 uses in `lib/` (#343, #413), `closeWhenSettled`
/// by the 13 screens and sheets that save and then leave, at 14 call sites
/// in `lib/`, two of them the household settings screen's Leave and Delete,
/// all outside this package (#464, #477, #1290),
/// `SessionMessenger` by those 13, the collection's add sheet and the
/// household's Recently deleted list, which say every bar through it, at 15
/// constructor calls in `lib/`, all outside this package (#464, #694, #413),
/// and
/// `BgeLoadingState`, `BgeEmptyState` and `BgeStateSliver` by the loading,
/// empty and denied surfaces of the feature screens, at 40, 51 and 74 call
/// sites in `lib/` (#49, #807). `BgeOnlineOnly`, `BgeOnlineOnlyLabel`,
/// `BgeOnlineOnlyNote`, `BgeOnlineOnlyMenu` and `BgeOnlineOnlyPopupMenuItem`
/// are on the controls that write straight to the server, at 38, 13, 10, 4
/// and 4 call sites in `lib/` (#49, #807). Each `lib/` count is of
/// constructor calls in every package, this one included: 5 of
/// `BgeInertButton`'s, 1 of `BgeOnlineOnlyLabel`'s and 1 of
/// `BgeOnlineOnlyNote`'s are inside this package's own widgets.
/// `BgeMenuButton` is both of the navigation shell's menu buttons, a first
/// page's and the rail's (#414).
/// `showBgeDialog` opens every dialog the app pushes, at 33 call sites in
/// `lib/`, all outside this package (#762, #1096). `BgeAlertDialog` is every
/// alert, the database recovery notice included, which is no route: 33
/// constructor calls in `lib/`, all outside this package (#646, #1399).
/// `BgeChoiceMenu` is the filter and sort menu of the sent invites, the
/// household invites, the staff households list, catalog browse, the
/// collection list and the nominations section, at 7 call sites in `lib/`,
/// all outside this package (#837).
/// `BgeNoteText` is the line under `BgeFieldNote`, the staff households'
/// search hint and the household form's game pool lines, at 4 call sites in
/// `lib/`, one of them inside this package (#837).
/// `BgeLoadMoreFooter` is the load-more button of every list that reads a page
/// at a time, at 12 call sites in `lib/`, all outside this package. Four of
/// the 12 had dropped keyboard focus while a page was read (#874).
/// `BgeSpinner` is the spinner of every busy control and working line, at 28
/// call sites in `lib/`, 3 of them inside this package, in the progress row
/// and the two refresh controls (#750).
/// `replaceSnackBar`'s 8 uses are 7 method calls and the filter sheet's one
/// tear-off. One of the calls is inside this package, in `SessionMessenger`,
/// which every screen that saves and then leaves says its bars through, and
/// which hides a bar it said once that bar's session has ended (#413).
///
/// Two surfaces deliberately do NOT use `BgePage`: `CrashReportPrompt` and
/// `BuildErrorView` render above the navigator with no `Scaffold` of their
/// own, so they are not pages. They share only the width constraint, which
/// they take from `BgeTokens.contentMaxWidth`.
///
/// New widgets belong here once a second call site wants them — not in
/// anticipation of one. Six exceptions, each by decision and told below:
/// `showBgePopup`, `BgeSearchField`, `BgeSyncStatusRelayScope`,
/// `BgeDangerZone`, `BgeShortSliverList` and `BgeBannerActions`.
/// `showBgePopup` came here with one call site, the game quick look, because
/// #707 placed the sheet-or-dialog launcher in this package for #709's
/// picker to open the same way. That picker, the collection entry picker, is
/// now its second.
/// `BgePopupCoverObserver` is part of it: the navigation shell installs one
/// on its nested navigator, so a pop-up opened from a page there hears of
/// the pages it opens (#414).
/// `BgeSearchField` came here with #715, whose Collection list was its one
/// call site, because #516's two lists, an event's Games tab and its Offer
/// games page, were designed with it to filter the same way as the user types.
/// Those two are its second and third.
/// `BgeSwitchField` moved here from the collection entry sheet, which has two
/// of them, for the server settings' reset-password switch, which #807 adds
/// in the same change: its third call site.
/// `BgeAvatar` came with #547 for two call sites at once, the household roster
/// and the event attendee rows, which name a person the same way (#603).
/// `BgeFieldNote` came with #547 for two call sites at once, the line under
/// the reach menu on the event form and on the profile form.
/// `BgeSyncBadge` and `BgeSyncStatusScope` came with #47 for every row the
/// sync queue owns at once: the household list's private badge, generalised,
/// the offer page's not-synced reason, and the collection and event rows,
/// which said nothing before. `BgeSyncMark` is part of them: `BgeCoverTile`
/// draws it, for a cover in the Collection grid, which has no room for the
/// badge's words. `BgeSyncStatusRelayScope` and `BgeSyncStatusData` came
/// with #960 for one call site, the collection entry picker, by that
/// issue's decision: they put the session's scope back over a pop-up on the
/// root navigator, which is above it, and belong beside the scope.
/// `BgeNestedRowsBox` came with #1048 for two call sites at once, the Games
/// and Collection lists, which hold a base game's expansions in it once
/// there are more than four.
/// `BgeExpansionsRow` came with #1048 for three call sites at once, the
/// Games list's row and the Collection list's entry and stack rows, which
/// carry a base game's 🧩 control at their end. `foldNested`, `BgeOpenRows`
/// and `BgeFoldedHandoffs` came with it for two call sites each, the Games
/// and Collection lists, which lay out, hold open and hand focus across a
/// base game's nested rows the same way.
/// `BgeOuterRoute` came with #1012 for two call sites at once, the auth shell
/// and the navigation shell inside it, whose pages are on navigators of their
/// own and don't otherwise hear of the pop-ups over the root one.
/// `BgePinnedFooter` came out of `BgePage` with #1037, for its second call
/// site: the catalog's quick look, a pop-up that pins a counting action
/// under its own scroll view and holds its footer to the page's rules.
/// `BgeDangerZone` came with #1272 for one call site, the household settings
/// screen, by that issue's decision: it is the shared section that every
/// settings screen's destructive actions go in, last on the page, so each
/// screen that gains one outlines and heads it the same way.
/// `BgeShortSliverList` came out of the Customize home page screen with
/// #1381, for that one call site, by that issue's decision: the style guide
/// allows a list whose rows are all built only through it, so that the next
/// screen with a handful of rows to move doesn't write its own.
/// `BgeBannerActions` came with #646 for one call site, the invite inbox's
/// outcome, by that issue's decision: the width rule its buttons follow on a
/// phone is private to this package.
/// `BgeTitleLink` came out of the catalog's quick look with #1279, for its
/// second call site: the event game quick look, whose title opens the
/// game's page in place of a View game button, as Home's does (#798).
/// `BgeGapAboveUnlessEmpty` came out of the catalog's quick look with #1477,
/// for its second call site: the profile page, whose sections read for
/// themselves and may draw nothing, as the quick look's may.
/// `BgeTextLink` came out of the plugin review's advisories with #526, for
/// an event's venue and its link: 2 call sites in `lib/`, both outside this
/// package.
/// `BgeCopyAction` came out of the API key's secret and the notifications'
/// Copy error with #526, for an event's venue and its link: 3 call sites in
/// `lib/`, all outside this package. The feedback review's copy isn't one: it
/// copies what is on screen and logs a failure.
/// `BgeShareLink` came with #525 for two call sites at once, the event's
/// and the game's More actions menus, which offer the link the shell shares.
/// `BgeOpenInAppBanner` came with #525 for one call site, the shell's host
/// for someone who opened a shared link in a browser, by that issue's
/// decision: it is the look of a banner above the shell's navigator, which
/// belongs beside `UnverifiedSessionBanner`, and shares its layout with
/// `BgeInlineBanner` through a rule private to this package.
library;

export 'src/banners/bge_banner_actions.dart';
export 'src/banners/bge_inline_banner.dart';
export 'src/banners/bge_offline_strip.dart';
export 'src/banners/bge_open_in_app_banner.dart';
export 'src/banners/bge_refresh_banner.dart';
export 'src/banners/bge_snack_bars.dart';
export 'src/banners/unverified_session_banner.dart';
export 'src/buttons/bge_copy_action.dart';
export 'src/buttons/bge_extended_fab.dart';
export 'src/buttons/bge_fab_label.dart';
export 'src/buttons/bge_inert_button.dart';
export 'src/buttons/bge_load_more_footer.dart';
export 'src/buttons/bge_refresh_button.dart';
export 'src/buttons/bge_submit_button.dart';
export 'src/connectivity/bge_connectivity_scope.dart';
export 'src/connectivity/bge_online_only.dart';
export 'src/connectivity/bge_online_only_menu.dart';
export 'src/connectivity/bge_online_only_popup_menu_item.dart';
export 'src/focus/bge_busy_in_view.dart';
export 'src/focus/bge_focus_handoff.dart';
export 'src/focus/bge_focus_node_registry.dart';
export 'src/focus/bge_focus_park.dart';
export 'src/focus/bge_focus_ring.dart';
export 'src/focus/bge_heading_anchor.dart';
export 'src/focus/bge_opened_row_watch.dart';
export 'src/focus/bge_outcome_focus.dart';
export 'src/focus/bge_pointer_focus.dart';
export 'src/focus/bge_row_focus_ring.dart';
export 'src/focus/focus_is_free.dart';
export 'src/focus/hand_focus_on.dart';
export 'src/focus/keep_focus_shown.dart';
export 'src/focus/node_takes_focus.dart';
export 'src/forms/bge_choice_menu.dart';
export 'src/forms/bge_dropdown_field.dart';
export 'src/forms/bge_field_note.dart';
export 'src/forms/bge_form_actions.dart';
export 'src/forms/bge_reach_options.dart';
export 'src/forms/bge_rejected_submit.dart';
export 'src/forms/bge_search_field.dart';
export 'src/forms/bge_switch_field.dart';
export 'src/forms/bge_text_field.dart';
// For a caller that says a busy button's label beside it, as
// `BgeInertButton` asks (#854, #1191).
export 'src/forms/live_error_announcer.dart' show LiveErrorRegion;
export 'src/images/bge_avatar.dart';
export 'src/images/bge_cover_expansions.dart' show BgeCoverExpansions;
export 'src/images/bge_cover_tile.dart';
export 'src/images/bge_image_source.dart';
export 'src/images/bge_stack_marker.dart';
export 'src/images/bge_thumbnail.dart';
export 'src/layout/bge_danger_zone.dart';
export 'src/layout/bge_gap_above_unless_empty.dart' show BgeGapAboveUnlessEmpty;
export 'src/layout/bge_heading.dart';
export 'src/layout/bge_keyed_sliver_grid.dart';
export 'src/layout/bge_keyed_sliver_list.dart';
export 'src/layout/bge_layout_toggle.dart';
export 'src/layout/bge_navigation_menu.dart';
export 'src/layout/bge_nested_rows_box.dart';
export 'src/layout/bge_outlined_row.dart';
export 'src/layout/bge_page.dart';
export 'src/layout/bge_pinned_footer.dart';
export 'src/layout/bge_row_expansions.dart';
export 'src/layout/bge_shelf.dart';
export 'src/layout/bge_short_sliver_list.dart';
export 'src/layout/bge_unfolding_cover_grid.dart';
export 'src/popups/bge_alert_dialog.dart';
export 'src/popups/bge_dialog.dart';
export 'src/popups/bge_popup.dart';
export 'src/popups/bge_web_semantics.dart';
export 'src/routes/any_route_over.dart';
export 'src/routes/bge_outer_route.dart';
export 'src/routes/close_when_settled.dart';
export 'src/routes/read_again_when_uncovered.dart';
export 'src/routes/session_messenger.dart';
export 'src/share/bge_share_link.dart';
export 'src/states/bge_empty_state.dart';
export 'src/states/bge_error_state.dart';
export 'src/states/bge_loading_state.dart';
export 'src/states/bge_saving_bar.dart';
export 'src/states/bge_spinner.dart';
export 'src/states/bge_state_sliver.dart';
export 'src/sync/bge_sync_badge.dart';
export 'src/sync/bge_sync_status_relay.dart';
export 'src/sync/bge_sync_status_scope.dart';
export 'src/text/bge_markdown.dart';
export 'src/text/bge_text_link.dart';
export 'src/text/bge_title_link.dart';
