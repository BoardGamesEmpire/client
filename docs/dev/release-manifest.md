# The release manifest

A small file that names the newest release for each channel and platform, so an
installed app can find out that a newer build exists (#827). CI rewrites it
after each release.

```
https://raw.githubusercontent.com/BoardGamesEmpire/client/channels/v1/channels.json
```

It lives alone on the `channels` branch, which shares no history with `master`.
The branch's log is the record of every move.

## What it holds

```json
{
  "channels": {
    "edge": {
      "android": {
        "version": "0.61.0",
        "buildNumber": 1234,
        "url": "https://github.com/BoardGamesEmpire/client/releases/download/v0.61.0/bge-0.61.0-android-universal.apk",
        "sha256": "02cd82ccc537226178fe0a63dbf5623eaeb3a6dd140475621336b516b9bee752",
        "notesUrl": "https://github.com/BoardGamesEmpire/client/releases/tag/v0.61.0",
        "publishedAt": "2026-12-25T11:44:47Z"
      }
    }
  }
}
```

| Field | Meaning |
| --- | --- |
| `version` | the release, as `major.minor.patch` |
| `buildNumber` | the build's own number. On Android it is the `versionCode`, which rises with every release |
| `url` | the file to download |
| `sha256` | that file's SHA-256, in lowercase hex |
| `notesUrl` | the release's page, with its notes |
| `publishedAt` | when it was published, in UTC |

It lists `edge` on Android only. Each other platform joins when its build is
attached to releases (#785), and `stable` when a release can be promoted to it
(#829). The web isn't listed: a web user runs whatever build their own server
serves.

## For whatever reads it

- **Ignore what you don't know.** Fields, channels and platforms can be added at
  any time. A channel or platform that isn't there has nothing to offer.
- **The path carries the format's version.** A change that would break a reader
  goes in `v2/channels.json`, and `v1/channels.json` is still written, because
  apps already installed go on reading it.
- **It can be about five minutes behind.** GitHub caches it for that long.
- **A failed read means nothing.** Keep quiet and try again later.

## How it is written

On a release commit, CI's `channel-manifest` job runs once `attach-android` has
put the APK on the Release. It takes the build number from the job that built
the APK, reads everything else back from the Release, checks that the `.sha256`
file matches the checksum GitHub holds for the APK, and writes the new file.
`push-channel-manifest` then pushes it. They are two jobs so that the one that
can write to the repository runs no Dart and no package's code.

- **A new release is named only once its APK is attached.** If it wasn't, the
  job is skipped and the manifest goes on naming the release before.
- **A channel never moves to a lower version.** Re-running an old release
  changes nothing.
- **Re-running the newest release replaces its APK.** Until that run finishes,
  the file can be missing or not match the manifest's checksum, so a re-run
  that fails has to be run again until it passes.
- **It never undoes another release's update.** If the branch moved after
  `channel-manifest` read it, the push job fails.
- **It never replaces a file it can't read.** The job fails instead, and
  someone has to repair the branch.

If either job fails, use "Re-run failed jobs" on the release commit's CI run.
When the push job says the branch has moved, or its artifact has expired (after
7 days), re-run "Release manifest" instead, and the push job runs again after
it. The next release would bring the manifest up to date as well.

To try the script without CI, run `tool/channel_manifest.dart` on any local
path. It needs no network.
