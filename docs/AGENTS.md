# Agent instructions for MenuBarPlayer

Read this before changing code. It records project decisions that are easy to rediscover the hard way.

## Project shape

- Native SwiftUI/AppKit menu bar app. SwiftPM only, no Xcode project.
- Package: `Package.swift`, swift-tools 6.2, platform macOS 26, `swiftLanguageModes: [.v5]`. Do not "fix" Swift 5 mode without a deliberate migration.
- App code: `MenuBarPlayer/` (UI, AppDelegate, Coordinator, Settings, Spectrum, volume, artwork). Sources: `MenuBarPlayer/Sources/`. Tests: `MenuBarPlayerTests/` (Swift Testing, `@testable import MenuBarPlayer`).
- Vendored code: `Vendor/mediaremote-adapter` (BSD-3, built by cmake into the bundle) and `Vendor/beefweb` (MIT upstream-master component for foobar2000). Do not edit vendored code casually; fork changes need a reason in the commit.
- Version truth: `VERSION` file. `CFBundleVersion` is derived at bundle time as digits of VERSION plus `0` (2.0.0 -> 2000). No Xcode project to bump.

## Non-negotiable rules

1. Never fake data. No playlist-as-queue, no guessed cover files, no invented stream paths, no pretending a seek/stop/shuffle worked. If a source cannot do a thing honestly, disable the control or show it read-only.
2. Never print, log, commit, or paste secrets. Plex, Jellyfin, Emby, Kodi, VLC, JRiver, and MPD credentials live in Keychain (`com.zm.menubarplayer.*`). Tokens may exist in memory only when building a request URL; never write them to logs, tests with real values, docs, or commit messages.
3. Build in the foreground. The maintainer explicitly does not want heavy-gate waiting. Run plain `make test` / `make app-arm` directly. (This overrides any older heavy-gate habit.)
4. Commit per logical batch, in normal prose, and push when the batch is done. Keep `git status` clean at handoff. Docs-only changes still need a changelog-shape check via `make test` if they touch CHANGELOG, but a pure README/docs change does not need a changelog entry.
5. Preserve stored user preferences. New settings need a registered default and a parse fallback; never silently reset a saved choice. Example: visualizer `shell` keeps raw value `ouroboros` so saved settings survive the rename; hidden Pulsar maps persisted `pulsar` to `spectrum` at parse time.
6. Match surrounding patterns. Sources are `@MainActor` classes conforming to `PlaybackSource`, with a pure Wire enum for parsing/building where possible, a Keychain copy of the MPDKeychain pattern for credentials, and the full wiring checklist in [SOURCES.md](SOURCES.md). Settings are `@Published ... { didSet { defaults.set(...) } }` plus a `Key` entry, a registered default, and an init assignment.
7. Verify visually when the change is visual. Unit tests do not prove a menu bar visualizer, seek bar, or volume drag feels right. If you cannot see it running, say so in the final message instead of claiming it works.
8. Reinstall only when asked. The maintainer installs to `/Applications/MenuBarPlayer.app` (never `~/Applications`; on macOS 27 menu bar items outside /Applications can get zero height). Build with `make app-arm`, replace the bundle, launch by path, verify PID and `codesign -dv` identifier `com.zm.menubarplayer`.

## Build and test

```bash
make test                  # changelog check + swift test (112 tests at 2.0.0)
make app-arm               # arm64 bundle in dist/
make verify                # both-arch bundle checks (needs make app first)
```

- Changelog check is real: `scripts/changelog.sh check` runs inside `make test`. Categories must stay in rank order Added > Changed > Deprecated > Removed > Fixed > Security, bullets under the correct heading. New user-facing behavior gets a bullet in the same commit.
- Swift 5 mode gotchas (all hit in this repo):
  - `await` is illegal inside a `??` autoclosure (`self.x ?? await f()`). Hoist to a var, `if x == nil { x = await f() }`, then use it.
  - `Substring` from `dropFirst()`/`dropLast()` does not assign to `String`; wrap with `String(...)`.
  - `@State`/`@Published` didSet persistence runs during init assignments; parse with fallbacks instead of assigning then patching, or the compiler complains that `self` is used before all stored properties are initialized.
  - macOS 27 SDK: `XMLParser(data:)` is non-optional; `FileManager.default.homeDirectoryForCurrentUser` is a property, not a function.
- Makefile gotcha: in recipes, a literal shell `$path` must be written `$$path`. Single `$path` expands as `$(p)` + `ath` and silently breaks verify checks (bitten twice in release verification).

## Architecture invariants

Details in [ARCHITECTURE.md](ARCHITECTURE.md). The invariants that matter most:

- **Single seek/volume truth.** Every drag path (SwiftUI controls and the AppKit popover mouse handler in AppDelegate) must behave identically. `PopoverDragState` (AppDelegate) holds cross-path state: `volume`, `seek`, `settledVolume`, `volumeHoldUntil`, `seekHold`, `seekHoldUntil`. Shown volume = `dragState.volume ?? settledVolume ?? volume`; shown position = `dragState.seek ?? seekHold ?? seekValue ?? predicted`. Changing one path without the other is the bug that caused three regressions in a row.
- **Seek honesty.** `Coordinator.canSeek` is the one predicate: needs an active source and duration > 0; MediaRemote additionally requires explicit `supportsSeek == true` (default-deny, because its nil means "unknown", not "yes"). `PlaybackState.supportsSeek` is set for MediaRemote in `publish()` at one choke point — never set it in only one publish path, or the 2s tick will clobber a correct `false` back to nil.
- **Inert means inert, undimmed.** A non-seekable seek bar must not react to clicks or drags at all (`.allowsHitTesting(canSeek)` plus explicit guards), but must look full-strength. Do not add opacity/disabled dimming back.
- **Sources report, Coordinator decides.** Sources publish `PlaybackState`; `Coordinator.recompute()` picks the winner (preferred source, else priority order, else Now Playing arbitration), and borrows `artworkURL`/`localPath` from a same-track candidate when the winner lacks them. Borrow only on title+artist match with compatible bundle identifier.
- **Polling sources are 2s + 300ms quick poll after send**, generation-guarded, with deduped publish/error reporting. Copy an existing source (MPDSource, VLCSource, or JellyfinSource) instead of inventing a new shape.
- **Visualizers are single-Canvas, 1/60 TimelineView, paused when reduced-motion or not playing.** A style whose radius is derived from `min(width,height)` is height-capped: widening the item only shifts it left. Fill the footprint (ellipse/parametrics) if it must render larger. Pulsar is intentionally hidden and labelled unfinished in code — do not resurrect it without matching the Plexamp reference recording.

## Release checklist

1. `make test` green.
2. Changelog `[Unreleased]` complete; docs updated in the same batch.
3. `make release VERSION=x.y.z` — bumps changelog + VERSION, retests, builds both DMGs + checksums, verifies, commits, tags locally. It never pushes.
4. `git push origin main vX.Y.Z` — the tag triggers `.github/workflows/release.yml` (tag must be on main, VERSION must match tag).
5. Confirm the GitHub release assets (arm64 DMG, x86_64 DMG, checksums.txt) and `shasum -a 256 -c checksums.txt` inside `release/`.

Current release: 2.0.0 (see VERSION and the GitHub v2.0.0 release). Signing stays ad-hoc; say so plainly in release notes.