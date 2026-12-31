# The published web image

CI publishes the web client's release build as a container image, so the
backend can copy it into its own image and serve it from the API origin
(BoardGamesEmpire/board-games-empire-backend#598). The image holds files and
nothing else, and it is never run.

```
ghcr.io/boardgamesempire/bge-client-web
```

## Tags

| Tag | Points at | Moves |
| --- | --- | --- |
| `edge` | the files of the newest release | with each release |
| `sha-<short>` | one release commit, named by the first 7 characters of its SHA | never |
| `X.Y.Z` | one release: the commit semantic-release tagged `vX.Y.Z` | never |

Only release commits are published. Every night, or when someone runs it, the
`Release` workflow releases the `feat`s, `fix`es and `perf`s merged since the
last release, as a `0.x` version for now (#419). That commit's image gets all
three tags. A merge doesn't move `edge` by itself, so `edge` can be a day or
more behind master, and its `revision` label names the release commit. Older
`sha-<short>` tags name ordinary merges, from when each one was published.

A backend release pins one of those, `bge-client-web:X.Y.Z@sha256:…`, rather
than `edge`. There is no `stable`, `latest`, `X.Y` or `X` tag. `stable`
arrives after alpha (#829).

Pin a digest, not a tag. `edge` moves whenever the built files change, and a
digest names exactly one image:

```dockerfile
COPY --from=ghcr.io/boardgamesempire/bge-client-web:edge@sha256:<digest> /web /srv/web
```

The tag in front of the digest is for readers and for Renovate, which uses
it to find the next digest. Docker resolves the digest alone.

## What the image holds

The release build of `apps/browser`, at `/web`:

- Built to be served at `/`, with no `--base-href`. Serving it under a
  sub-path needs a build with one.
- JavaScript only. The wasm build waits until the browser suites run under
  wasm (#420).
- CanvasKit, the renderer, and its Roboto fallback font, served from the
  page's own origin rather than gstatic.com, so an instance with no internet
  access still renders. Glyphs that Roboto lacks may still be fetched from
  fonts.gstatic.com (#421).
- No service-worker registration. Flutter's service worker is deprecated
  and only unregisters itself, so the bootstrap leaves it out. The stub
  `flutter_service_worker.js` still ships, unused.
- `sqlite3.wasm` and `drift_worker.js`, checked against the SHA-256s
  committed in `tool/fetch_web_assets.dart`.
- No tooling dotfiles.

The same commit builds the same files, wherever it is checked out. Flutter
writes one map into `flutter_bootstrap.js` in the order the filesystem lists
the CanvasKit files, which differs between machines, so the build script
sorts it.

| Label | Value |
| --- | --- |
| `org.opencontainers.image.source` | this repository |
| `org.opencontainers.image.revision` | the full commit SHA |
| `org.opencontainers.image.version` | what the build wrote into `version.json` |
| `org.opencontainers.image.created` | the commit's date, not the build's |
| `io.github.boardgamesempire.web.files` | a hash of the files under `/web`, below |

The image is a single manifest, not an index, so `COPY --from` works the
same on every platform. A build for any platform other than the image's own
(`linux/amd64`) gets an `InvalidBaseImagePlatform` warning from BuildKit,
but copies the same files.

## Inspecting an image

A `FROM scratch` image has no command, so `docker create` needs a
placeholder argument. Nothing runs: the container only gives `docker cp`
something to copy from.

```sh
id=$(docker create ghcr.io/boardgamesempire/bge-client-web:edge placeholder)
docker cp "$id:/web" ./web
docker rm "$id"
```

To read the digest and labels without pulling the files:

```sh
docker buildx imagetools inspect ghcr.io/boardgamesempire/bge-client-web:edge
docker buildx imagetools inspect ghcr.io/boardgamesempire/bge-client-web:edge \
  --format '{{json .Image.Config.Labels}}'
```

The `files` label is `sha256:` followed by the first field this prints, run
in a copy of `/web`. It hashes each file's path and contents, and nothing
else:

```sh
find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum
```

## Which build is this?

Only releases are published, so a version names one build.

To see which one a deployment serves, read the version its build wrote:

```sh
curl https://<host>/version.json
```

A feedback report from the web app carries the same version as its
`appVersion`.

To read a web report's stack trace, copy the files out of that release's
image, `bge-client-web:X.Y.Z`, with the `docker create` commands above. The
line and column numbers in the trace point into its `main.dart.js`. An
`X.Y.Z` tag never moves, so an old report's file can always be fetched.

A build made locally reports the last release's version, whatever it was
built from, so the version doesn't identify one.

## How it is published

The `publish-web` job in `.github/workflows/ci.yaml` publishes a release
commit that `.github/workflows/release.yaml` pushed to master, once every gate
job and `build-web` have passed. It builds the image
with `apps/browser/Dockerfile` from `build-web`'s artifact, the files that
job checked. It pushes by digest, checks that digest from `linux/amd64` and
`linux/arm64`, and only then writes the tags.

Every commit that gets that far gets its `sha-<short>`. `edge` moves to the
commit's image only when all three of these hold:

- The commit is on master: master's tip is the commit or a descendant of it.
- No newer commit on master has a `sha-<short>`. An older commit's publish
  that runs late, or a re-run of one, leaves `edge` where it is, so `edge`
  never moves back.
- The image's `files` label differs from `edge`'s. When there is no `edge`
  yet, or it has no `files` label, they count as different.

The job reads everything it decides on before it writes a tag, so a run
that fails while reading writes nothing, and its commit does not count as
published. It writes `sha-<short>` before moving `edge`. The job's summary
says whether `edge` moved, and which condition held it back when it did not.
Only one `publish-web` job runs at a time and the rest wait in a queue, so
no other run can write a tag between this run reading the tags and writing
its own.

`X.Y.Z` is written only on the commit its `vX.Y.Z` tag names (#419). The
`Release tag` job, which `publish-web` needs, looks that tag up. An `X.Y.Z`
that already names this digest is reused, and one that names another digest
stops the job, since version tags never move. A `v` tag that disagrees with
the root pubspec's version stops `Release tag`, so no image tag is written.

A `sha-<short>` never moves. "Re-run failed jobs" can retry a failed publish
for a week after the run, while `build-web`'s artifact is kept. After that,
"Re-run all jobs" builds the files again. If the failed attempt wrote
`sha-<short>`, which happens only in the job's last step, the re-run checks
and tags that image rather than pushing another. If it failed before then,
any image it pushed stays untagged, and the re-run pushes a new one.

After a release tag pushed by hand, re-run that commit's `Release tag` job,
not `publish-web`. A re-run job keeps the outputs of the jobs it needs from
the earlier attempt, so `publish-web` alone would still read the empty tag
that `Release tag` found the first time. Re-running `Release tag` re-runs
`publish-web`, `github-release` and the Android jobs after it.

The package is public, so source builds of the backend and Renovate pull it
without credentials. A public package cannot be made private again.

## Building it locally

To try the image before CI publishes it:

```sh
melos run build-web
docker build -f apps/browser/Dockerfile -t bge-client-web:local apps/browser/build
```

`melos run build-web` fetches the drift runtime files, then runs
`tool/build_web.dart`, the same script CI's `build-web` job runs. It empties
the output first, because `flutter build web` keeps files from earlier
builds. It builds with the published flags, removes the tooling dotfiles,
and checks the result. With codegen current, its files are the ones a
published build of the same commit holds.
