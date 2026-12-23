# plugins

The plugin admin screens (#238). A plugin adds something to a server, such as a
source of game data. An admin lists the plugins the server has installed.

## Nothing is cached

The screens read from the server whenever they open and whenever they come back
into view, and every change goes straight to the server. There is no drift
table or web store.

## Who sees what

Every screen reads the session's `CallerAccessRepository` for the `Plugin`
resource type (#456). Adding a plugin needs `manage` on all of them: an API key
scoped to some plugins can't add one.

## What a row says

The name, or the slug when the server can't read the plugin's manifest, the
version and category, one line for where the plugin stands, and which processes
to restart when a change waits on it. An uninstalled plugin, and one whose
manifest the server can't read, has no page to open.

## Wiring (owned by `app_shell` and the platform compositions)

- **Scope**: `CallerAccessInstaller` asks about `pluginResourceTypes` in both
  user-scope installer lists.
- **Localizations**: `PluginsLocalizations.delegate`, registered by `BgeApp`.
