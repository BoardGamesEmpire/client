# privacy_policy

The active server's privacy policy (#593): the text the server's operator
keeps there, readable by anyone, signed in or not.

## Shape

- `PrivacyPolicyScreen`: the page. It names the server, shows the date the
  text last changed (a date in UTC, since a policy file's date is midnight
  UTC), and draws the text as `BgeMarkdown` with no image fetched and every
  link opened outside the app. Where the policy can be read in more than one
  language, a button names the language shown and opens a list of them; the
  one marked is the one the server served, which can differ from the one asked
  for. It reads its cubit from the context.
- `PrivacyPolicyCubit`: the read. It asks with the app's current locale as
  `Accept-Language` and sends `lang` only once the reader has picked a
  language, so a signed-in reader's stored language keeps winning until then.
  The last read wins: an answer to an earlier language, or an earlier retry,
  that arrives late changes nothing. A failure of the remote ends in
  `PrivacyPolicyFailed`, whose page offers Try again.

Online only: nothing is stored on the device, and the page is for reading. It
asks the reader to acknowledge nothing and keeps no record of who read it. The
remote and the endpoint come in as parameters, so this package never imports
`package:di`.
