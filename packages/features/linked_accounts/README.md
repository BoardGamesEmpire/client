# linked_accounts

The signed-in user's upstream accounts (#1051), such as their BoardGameGeek
username: list them, unlink any, and link a BoardGameGeek account by username.

## Shape

- `LinkedAccountsScreen`: the page Settings opens. It makes its own bloc, and
  is given the remote, the locale, and what opens the server's privacy policy
  and an account's page.
- `linkUsernameControl`: the BoardGameGeek username field's checks, the
  server's own.
- `LinkedAccountsBloc`: the list and its two writes. Reads are dropped while
  one is out, and so is a second write. A write settles without a second
  request where the answer is certain. Where it isn't, such as a link whose
  answer was lost, the list is read again and what it holds decides.

Online only: nothing is stored on the device. The remote comes in as a
parameter, so this package never imports `package:di`.
