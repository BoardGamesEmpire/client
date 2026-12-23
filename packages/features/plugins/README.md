# plugins

The plugin admin screens (#238). A plugin adds something to a server, such as a
source of game data. An admin lists the plugins the server has installed, adds
one from a link or a file (#236), opens one's page and turns its Server switch
on or off.

## Nothing is cached

The screens read from the server whenever they open and whenever they come back
into view, and every change goes straight to the server. There is no drift
table or web store.

## Who sees what

Every screen reads the session's `CallerAccessRepository` for the `Plugin`
resource type (#456). Adding a plugin and using its Server switch need `manage`
on all of them: an API key scoped to some plugins can't.

## What a row says

The name, or the slug when the server can't read the plugin's manifest, the
version and category, one line for where the plugin stands, and which processes
to restart when a change waits on it. An uninstalled plugin, and one whose
manifest the server can't read, has no page to open.

## Adding a plugin

The Add plugin page gives the server a plugin artifact, by link or from a file,
with the SHA-256 checksum its author published. The server checks the file
against it; the app never fills it in from the file, which would check the file
against itself. An answer can take minutes, so a post that ends without one is
looked up by its checksum, once by itself and again on request.

`PluginAddBloc` owns the chosen file, and releases it when another takes its
place or the page closes, never while a post still reads it.

## Reviewing and installing

The review page takes a checksum and always reads the server by it, so a reload
and a shared link open it too. It says what the plugin is, who decides each
permission it asks for, the security problems npm lists for its packages, and
what the server found in its code.

A critical permission, a forbidden import and a package with a serious known
problem are each retyped, in a field right under them. An advisory check that
could not run is a box to tick instead. When the server says that the review is
out of date, the page reads it again and keeps what was typed for each name it
still asks for. An install that got no answer can be sent again: the server
installs once.

The app installs, but doesn't update: a plugin that is installed already is
shown without an Install button.

## A plugin's page

What it is and where it came from, where it stands, the Server switch and what
it adds. An install leaves the plugin switched off, and the page says so above
the button that switches it on. Switching off asks first. One change goes at a
time, and the page reads the plugin again after every answer, lost ones
included, so the banner reports what the server now says.

## Wiring (owned by `app_shell` and the platform compositions)

- **Scope**: `CallerAccessInstaller` asks about `pluginResourceTypes` in both
  user-scope installer lists.
- **Localizations**: `PluginsLocalizations.delegate`, registered by `BgeApp`.
- **Routes**: `/admin/plugins`, with a Plugins section on the admin dashboard,
  and beneath it `installed/<slug>`, `add` and `artifacts/<sha256>`. A posted
  plugin goes on to its review and an installed one to its page, each in place
  of the page before, so Back is the list.
- **Choosing a file**: `PluginArtifactPicker`, registered at the root by each
  platform. Without one, a plugin is added by link alone.
- **Names elsewhere**: `readPluginNames` gives the DataGateway screens the
  name of the plugin a DataGateway comes from (#962), read only for a caller
  who reads every plugin.
