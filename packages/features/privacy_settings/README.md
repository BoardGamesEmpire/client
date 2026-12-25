# privacy_settings

The Privacy page under a server's section of Settings (#1332, #491, #1438):
whether others see that the user is typing, whether friends see their
collection, who may invite them to a household or to an event, and who may
send them friend requests.

## Shape

- `PrivacySettingsCubit`: one user session's settings on a server. It reads
  them and saves each setting on its own, one request out at a time, and the
  last choice wins. The page listens to it, and so can anything else that needs
  a setting, through `watch`, so whoever holds it closes it. A save that
  fails is told until its setting is changed again or a read shows what was
  asked for, and a request that got no answer is remembered as a doubt about
  what the server holds.
- `PrivacySettingsScreen`: the page. It is given the cubit, and reads through
  it each time it opens.
- `PrivacySettingsState`: what the session has read, with the changes being
  saved laid over it in `shown`.

Online only: nothing is stored on the device. The remote comes in as a
parameter, so this package never imports `package:di`.
