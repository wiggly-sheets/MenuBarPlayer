# Development

## Prerequisites

- Xcode 27 with the macOS 26 SDK. CI requires the macOS **27.x** SDK on the runner and fails otherwise; the package targets macOS 26.
- SwiftPM only — there is no `.xcodeproj`.
- `cmake` (`brew install cmake`) — required by app/bundle targets to build the vendored mediaremote-adapter.
- `create-dmg` (`brew install create-dmg`) — required by DMG targets only.

## Everyday commands

| Command | What it does |
| --- | --- |
| `make test` | `./scripts/changelog.sh check` + `swift test` (112 tests, 26 suites at 2.0.0) |
| `make build` | Debug executable via SwiftPM |
| `make app-arm` / `make app-intel` / `make app` | Release bundles in `dist/` (ad-hoc signed, identifier `com.zm.menubarplayer`) |
| `make dmg` / `make dmg-arm` / `make dmg-intel` | DMGs in `release/` |
| `make release-artifacts` | Both DMGs + `release/checksums.txt`, then verifies checksums |
| `make verify` | Both bundles: version == VERSION, exact arch, icon, helper/framework/Beefweb contents, `LSUIElement`, ad-hoc signature; mounts DMGs if present |
| `make install` / `make run` | Copy host-arch bundle to `/Applications` (and launch for `run`) |
| `make icon` | Regenerate `Resources/AppIcon.icns` via `scripts/make-icon.swift` |
| `make release VERSION=x.y.z` | Changelog bump + VERSION file, `make test`, release artifacts, verify, commit, local tag. **Never pushes.** |
| `make release-notes VERSION=x.y.z` | Print the changelog section for a version (used for GitHub release notes) |

Install target is `/Applications`, deliberately: on macOS 27 an app launched from outside /Applications can get menu bar items with zero height (and Thaw then cannot place them). Do not "fix" this to `~/Applications`.

## Testing

- Swift Testing (`@Suite`/`@Test`/`#expect`), `@testable import MenuBarPlayer`.
- Wire parsers are pure enums and are tested with recorded fixtures (JSON/XML/status payloads). Use fake tokens in fixtures — never real credentials.
- Coordinator arbitration, artwork/localPath borrowing, and `canSeek` have dedicated tests in `CoordinatorTests.swift`.
- Sources that are not installed locally (Kodi, JRiver, Swinsian, Jellyfin/Emby/Lyrion servers, DeaDBeeF) are parser/unit-tested only. Say so when handing off; do not claim live verification you did not do.

## Changelog rules

`CHANGELOG.md` follows a shared shape and `scripts/changelog.sh check` enforces it inside `make test`:

- `## [Unreleased]` on top, then versioned sections newest first.
- Categories in rank order: Added, Changed, Deprecated, Removed, Fixed, Security.
- One bullet per user-visible change, written for users (what changed, not internal plumbing).
- `make release` rolls `[Unreleased]` into `## [x.y.z] - YYYY-MM-DD` and clears it.

Docs-only changes (README, `docs/`) do not need a changelog bullet, but `make test` must still pass.

## Versioning and releases

- `VERSION` is the single source of truth (currently `2.0.0`).
- Bundle version = digits of VERSION + `0` (2.0.0 -> `2000`, 1.1.0 -> `1100`), set by the Makefile at bundle time. `MenuBarPlayer/Info.plist` in-repo versions are placeholders.
- Release flow (shared wiggly-sheets contract):
  1. `make release VERSION=x.y.z` locally (commit + tag `vX.Y.Z`, no push).
  2. `git push origin main vX.Y.Z`.
  3. `.github/workflows/release.yml` runs on the tag: checks the tag is on the default branch and matches VERSION, runs tests, builds + verifies both DMGs, extracts notes via `./scripts/changelog.sh notes`, creates the GitHub release with both DMGs + `checksums.txt`.
- Signing stays ad-hoc (`codesign --force --sign -`). Releases are not notarized; release notes and README must keep saying so honestly.
- CI (`.github/workflows/ci.yml`) runs on push/PR to main: select Xcode 27 + macOS 27 SDK, `brew install cmake`, `make test`, `make build`, `make app`, `make verify`.

## Repo layout

```text
MenuBarPlayer/            app sources (UI, coordinator, settings, spectrum, volume)
MenuBarPlayer/Sources/    playback sources + wire parsers + keychains
MenuBarPlayerTests/       Swift Testing suites
Resources/AppIcon.icns    app icon (make icon)
Assets/icon.png           README header icon (sips from the icns)
Vendor/mediaremote-adapter  Now Playing helper (BSD-3)
Vendor/beefweb/           bundled foobar2000 component (MIT)
scripts/                  changelog.sh, release.sh, make-icon.swift
docs/                     this documentation set (start at docs/README.md)
.github/workflows/        ci.yml, release.yml
Makefile                  every build/release target (make with no args lists them)
VERSION, CHANGELOG.md, README.md, LICENSE (MIT)
```

Generated output (`build/`, `dist/`, `release/`, DMG staging dirs) is gitignored.