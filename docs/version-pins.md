# Version pins

Three versions are written down in the manifests. Everything else these manifests install is
either a package whose version the distro chooses, or a download whose bytes are pinned by
checksum rather than by a number, so there is nothing to bump.

```sh
./scripts/versions.sh
```

prints the three with what each upstream serves right now, and changes nothing. It exits 0
when all are current, 1 when one is behind or a coupled pin only half-matches, and 2 when a
row could not be judged — an unreachable upstream is never reported as current, because a
check that did not run must not look like a check that passed.

| Pin | Where | Upstream |
| --- | --- | --- |
| comtrya | `manifests/base/comtrya.yaml`, `{% set comtrya_version %}` | `github.com/comtrya/comtrya/releases` |
| Tiling Shell | `manifests/base/desktop.yaml` | `extensions.gnome.org/extension/7065/tiling-shell/` |
| Selawik | `manifests/base/fonts.yaml` | `github.com/microsoft/Selawik/releases` |

The script reads the pinned values back out of the manifests rather than keeping its own
copy, so there is still exactly one place to edit. It needs `curl` and network access to
GitHub and extensions.gnome.org.

## comtrya

The version is written once, at the top of `manifests/base/comtrya.yaml`, and everything
else reads it from there: the download and the symlink in that manifest, `bootstrap.sh`,
`scripts/check.sh` and the CI workflow.

Before bumping, read the release notes. `docs/comtrya-behaviour.md` records what the pinned
version actually does, which is not always what the published documentation says — the
documentation describes `main`. A bump is the moment to re-check anything in that file the
manifests depend on, because the new release may be the one that changed it.

```sh
$EDITOR manifests/base/comtrya.yaml        # change comtrya_version only
comtrya -d manifests apply -m base.comtrya # with the old comtrya still running
comtrya --version                          # the new one
comtrya -d manifests apply                 # must be a no-op
```

The new release lands in `/usr/local/lib/comtrya/<version>/` and the symlink moves, so the
binary running the upgrade is never overwritten. Once nothing points at the old version,
remove it:

```sh
ls -l /usr/local/bin/comtrya               # confirm where the symlink points
rm -rf /usr/local/lib/comtrya/v0.11.0
```

Update `docs/comtrya-behaviour.md` if anything it records has changed, and `README.md` if
the example path there no longer matches.

## Tiling Shell

**The newest version is not necessarily the right one.** extensions.gnome.org serves a
different build per GNOME Shell version, and the highest-numbered one may support only
older shells. When this was written, version 78 was served for shells 42–44 while the fleet's
shell got version 77; installing 78 would have left an extension that does not load. Ask
what is served for the shell the fleet actually runs:

```sh
gnome-shell --version                      # the fleet's shell, on a fleet machine
curl -fsS 'https://extensions.gnome.org/extension-info/?uuid=tilingshell@ferrarodomenico.com&shell_version=51'
```

In `shell_version_map`, the entry for that shell gives `pk`, which is the `version_tag` in
the download URL, and `version`, which is the version in the bundle's `metadata.json`. From a
machine that is not a fleet machine — a container, say — pass the shell to the checker
instead: `./scripts/versions.sh --shell 51`.

Download the candidate and hash it before touching the manifest:

```sh
curl -fsSL -o /tmp/tilingshell.zip \
  'https://extensions.gnome.org/download-extension/tilingshell@ferrarodomenico.com.shell-extension.zip?version_tag=<pk>'
sha256sum /tmp/tilingshell.zip
unzip -p /tmp/tilingshell.zip metadata.json | grep -E '"version"|"shell-version"'
```

Then edit `manifests/base/desktop.yaml`. **Five places move together**, and a bump that
misses one is worse than not bumping:

1. the `version_tag` in the `file.download` URL,
2. the cached filename it downloads to, `tilingshell-<version>.zip`,
3. the `sha256`,
4. the same cached filename again in the `zip=` line of the extract guard,
5. the guard's own test, `grep -q '"version": <version>'`.

The guard is a substring match, so `"version": 77` is also satisfied by `770`. If the new
version's digits begin with the old one, tighten the pattern to `'"version": 77[,}]'` while
you are there.

Verify with a real run, twice:

```sh
comtrya -d manifests apply -m base.desktop   # extracts the new bundle
comtrya -d manifests apply -m base.desktop   # must be a no-op
```

A half-bump shows up here as the second run extracting again, forever: the guard never
matches what the URL delivered, so it re-extracts on every apply. CI cannot catch that — a
`--dry-run` does not execute `command.run` — but `./scripts/versions.sh` reports the
disagreement between the filename and the guard. The shell only scans
`/usr/share/gnome-shell/extensions` at startup, so the new version needs a logout and login
before it loads.

## Selawik

Upstream's only release is 1.01, from 2015, so treat this as frozen and expect the row to
stay current. If a release ever appears, the URL tag and the `sha256` in
`manifests/base/fonts.yaml` change together:

```sh
curl -fsSL -o /tmp/selawik.zip https://github.com/microsoft/Selawik/releases/download/<tag>/Selawik_Release.zip
sha256sum /tmp/selawik.zip
unzip -l /tmp/selawik.zip '*.ttf'
```

Check that last one against the guard's `expected=` list of face filenames. That guard tests
which faces exist, not a version, so a release that renames or adds a face needs the list
updated too, or the extraction would keep declaring a partial install complete.

## What is deliberately not pinned

- **Fedora packages and groups** (`dev-tools`, `fonts`, `zram`, `codecs`) — the release
  chooses the version, which is the point of using the distro.
- **The two COPRs** (`jdxcode/mise`, `che/nerd-fonts`) and **the vendor repositories**
  (Chrome, Brave) — a repository is a moving target by design; the signing key is what is
  trusted, not a version.
- **Flatpaks** (Zed, Gearlever, Pika Backup) — each project publishes to Flathub and the
  machine takes what is current.
- **RPM Fusion** — `codecs.yaml` builds the release URL from `os.version` at runtime instead
  of writing a number down, so it follows the Fedora release with no maintenance. This is the
  pattern to reach for when upstream's URL can be derived.

The eight **corefonts and EUupdate archives** in `fonts.yaml` have versionless URLs and are
pinned by `sha256` alone. There is no newer version to move to — they are the 2013-era
archives they will always be — so a checksum mismatch is an integrity incident, not an
upgrade. Investigate it rather than re-hashing and moving on:

```sh
sha256sum /var/cache/fleet-fonts/*
```

## Adding a pin

Write a version in exactly one place that everything else reads, the way `comtrya_version`
does, or derive it at runtime the way `codecs.yaml` does. Then add a row to
`scripts/versions.sh` and a section here. A pin that nothing checks is a pin that quietly
rots, and the only reason these three are manageable is that there are three of them.
