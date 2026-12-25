# profile

People's profiles on the active server. The user's own opens at `/profile`,
as the page everyone else's profile uses (#1477). The form that edits it, and
chooses its reach and whether search finds them, is a page of Settings, at
`/settings/profile` (#547), which that page's *Edit* opens too. Their first and
last name are changed on a page of their own beside it, at `/settings/name`
(#1478).

## Nothing is cached

A profile is read whenever a screen that shows it opens, and every save goes straight
to the server. There is no drift table or web store. Offline, Save is
disabled and says why, and the fields are read-only.

## Shape

- `ProfileBloc`: reads the profile, then saves one patch at a time. A read
  asked for while another is out replaces it, so only the last one lands. A
  second Save while one is out sends nothing. A save that lands takes the
  server's answer as the profile, so the form shows what was stored: the
  server trims text and sanitizes the bio. A failed save says why until the
  next edit, and so does a save that landed.
- `ProfileScreen`: the form's page. Loading; a failed read and a profile the server
  doesn't have yet, each with Try again, which keeps focus on the title; then
  the avatar, name and `@username`, read-only, above the form.
- `ProfileForm`: the fields, in five headed groups (About you, Playing,
  Practical details, Who can see your profile, Search), with Save at the
  end. Save sends only what changed, and is disabled until something has. A
  field left as stored isn't sent, so it is never checked against its cap.
  The form owns its `FormGroup`, and takes a new profile's values whenever
  it is handed a new `initial`, so its parent doesn't key it.
- `profilePatchOf`: the diff behind Save. Text is compared and sent trimmed,
  as the server trims it, apart from the bio, which is Markdown: its leading
  spaces can be structure, so it is kept as typed. Lengths are measured as
  the server measures them, by `serverStringLength`.

- `UserProfileScreen`: the page everyone's profile uses, another person's
  (#540) or, with `UserProfileScreen.own`, the user's (#1477): avatar and
  names, bio, and how they play. The user's own has *Edit*, says how the
  profile is set, and is read again as whatever covered it leaves, and as a
  save on the form ends. A failed read keeps the profile and says it may be
  out of date.
- `ProfileSection`: what draws under the profile there, in the order given
  and whatever the profile's read says. Each has an id and is a widget of the
  feature that owns its data, so the shell composes them.

- `YourNameScreen` and `YourNameCubit`: the first and last name. They are the
  session's, not the profile's, so the shell passes in the auth repository's
  save and its session read. Only a name that differs from what the server
  holds is sent, trimmed, and an emptied one is cleared. With nothing changed,
  the names no save there has stored are sent as shown, since the session can
  be behind the server. The session is read
  again after a save, and after one that may have landed. What that read
  answers never changes what the page says of the save.

The remote is `UserProfileRemoteDataSource` in `network_interface`.

## Export

`ProfileExporter` is the `profile` category of "Export your data" (#91). It
holds the account, from the cached session, and the profile, read from the
server each time, owner-only fields included. No credential is in it, nor the
account's ban, anonymous or two-factor state.

The profile isn't cached, so an export made offline, or one whose read takes
over 20 seconds, has the account alone. The file says so
(`"detailsStatus": "unavailable"`), and the export screen warns before it is
saved.

The account is as this device last received it. While the session is one
restored offline that the server has yet to confirm, the export screen warns
that the profile may be out of date.
