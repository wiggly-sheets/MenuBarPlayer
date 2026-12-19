# Architecture

## Code map

| Path | Role |
| --- | --- |
| `MenuBarPlayer/main.swift` | App entry point |
| `MenuBarPlayer/AppDelegate.swift` | Status item lifecycle, popover hosting, AppKit mouse-drag handling for popover slider hit-testing, right-click menu, notifications, sleep timer |
| `MenuBarPlayer/Coordinator.swift` | Owns all sources, arbitration, active-source publish, artwork/localPath borrow, queue availability, `canSeek` |
| `MenuBarPlayer/Model.swift` | `SourceID`, `Track`, `PlaybackState`, `QueueItem`, `PlaybackCommand`, `RepeatMode`, `TransportControl`, `VisualizerStyle`, `SeekBarStyle`, enums |
| `MenuBarPlayer/PlaybackSource.swift` | Source protocol: `id`, `onUpdate`/`onError`, `start`/`stop`, `send`, `supportsQueue`, `supportsQueueJump`, `fetchQueue` (defaults: no queue) |
| `MenuBarPlayer/PopoverView.swift` | Popover UI: artwork, title/artist/album, transport row, flat/waveform/blocks seek bar, volume, output/source pickers, queue panel |
| `MenuBarPlayer/StatusItemContentView.swift` | Status item SwiftUI content, shared 60 fps `VisualizerClock`/`VisualizerTickView`, and `PopoverVisualizerView` |
| `MenuBarPlayer/Settings.swift` | `AppSettings` ObservableObject; each persisted setting is one `@UserDefault` property with its default and any parse fallback in the wrapper |
| `MenuBarPlayer/SettingsView.swift` | Settings UI; Sources tab is one `Section(header:)` per source plus Priority and Diagnostics |
| `MenuBarPlayer/Spectrum*.swift` | Spectrum tap (system output), FFT precompute, display state, `WaveformBuckets` (160 buckets) and central file resolver; split into `SpectrumBands`, `SpectrumAnalyzer`, `SpectrumDisplay`, `WaveformBuckets`, `SampleBox`, `BoundedDownloadDelegate` |
| `MenuBarPlayer/SystemVolume.swift` | CoreAudio default-output volume; tries HAL elements [1, 2, 0] (built-in speakers expose volume only on element 0) |
| `MenuBarPlayer/ArtworkStore.swift` | Image loading/caching for `Track.artworkURL` values (http/https/file/synthetic schemes); no auth headers — sources must embed any needed token in the URL in memory |
| `MenuBarPlayer/OutputDevices.swift` | Output device enumeration for pickers |
| `MenuBarPlayer/Sources/*Source.swift` | One source per player/server (see SOURCES.md) |
| `MenuBarPlayer/Sources/*Wire` (inside source files) | Pure parse/build functions (`MPDWire`, `MPVWire`, `VLCWire`, `JellyfinWire`, `PlexampWire`, `KodiWire`, `JRiverWire`, `FoobarWire`, `LyrionWire`, `EmbyWire`, `MediaRemoteWire`) — unit-tested with fixtures |
| `MenuBarPlayer/Sources/Keychain.swift` | One KeychainItem plus per-source credential facades |
| `Vendor/mediaremote-adapter` | Vendored Now Playing helper (BSD-3), built by cmake; forked for queue jump (command 131 with offset+content-id) and 100-item queue reads |
| `Vendor/beefweb` | Bundled upstream-master Beefweb component for foobar2000 (MIT); Settings install button copies it into foobar2000 user-components |
| `scripts/changelog.sh` | Changelog shape check + release notes extraction (`make test` runs `check`) |
| `scripts/release.sh` | Invoked by `make release VERSION=...` |
| `scripts/make-icon.swift` | `make icon` regenerates `Resources/AppIcon.icns` |

## Data flow

1. Each enabled source polls its player (typically 2 s, plus a 300 ms quick poll after a send) and publishes `PlaybackState` through `onUpdate`.
2. `Coordinator` keeps the latest state per source and runs `recompute()` on every publish:
   - Winner = pinned preferred source if it has a session, else the saved priority order (when enabled), else Now Playing arbitration: the MediaRemote state masks duplicate Spotify/Apple Music candidates for the same bundle, then playing > paused > stopped, newest wins a tie.
   - Before publishing, if the winner has no `artworkURL` or no `localPath`, it borrows from another candidate reporting the same track (title + artist match, compatible `sourceBundleIdentifier`). This is how Apple Music gets cover art and how Plexamp-through-MediaRemote pre-populates waveforms.
   - Publishes `state` and `activeSource`; the menu bar, popover, notifications, and spectrum gate all observe these.
3. Transport sends go through `Coordinator.send`, which converts `.seekRelative` to a clamped absolute `.seek` and gates `.playAtPosition` on `supportsQueueJump`. Sources that cannot do a command must no-op honestly, never fake it.
4. Spectrum/visualizer runs only while the winning state is playing (AppDelegate gate); the menu bar overlay and the popover both draw with the shared `MenuBarVisualizerPainter` on a 1/60 main-run-loop timer (paused for reduced motion or when not playing).

## Seek and volume drag paths (read before touching sliders)

There are **two** input paths for popover sliders and they must stay in sync:

- SwiftUI controls in `PopoverView` (Slider onEditingChanged, DragGesture for waveform/blocks).
- The AppKit mouse handler in `AppDelegate` (hit-tested frames `popVolume`, `popProgress`, `ctl-*`) which intercepts real drags before SwiftUI sees them.

Shared state lives in `PopoverDragState` (AppDelegate): `volume`, `seek`, `settledVolume`, `volumeHoldUntil`, `seekHold`, `seekHoldUntil`.

- Shown volume = `dragState.volume ?? dragState.settledVolume ?? volume`. On release (either path) the dropped value becomes `settledVolume` and `volumeHoldUntil = now + 3s`; the 1 s poll may not overwrite `volume` during the hold unless the system value already matches within 0.02, at which point the hold settles and clears. Symptom of breaking this: slider snaps back to the old value, then jumps forward a second later (or never lands, if element-0-only speakers are mishandled in `SystemVolume`).
- Shown position = `dragState.seek ?? dragState.seekHold ?? seekValue ?? predicted`. On release (either path) the target becomes `seekHold` for up to 4 s; the position `onChange` clears it when the reported position is within 1.5 s of the target, and the 1 s loop times it out and re-anchors. This is the "thumb stays at the dropped spot until the player confirms" behavior for all seekable sources.
- `Coordinator.canSeek` is the only seek predicate: active source present, duration > 0, and for MediaRemote an explicit `supportsSeek == true` (default-deny). Non-seekable bars use `.allowsHitTesting(canSeek)` plus explicit guards — full-strength appearance, zero reaction. Do not reintroduce dimming.
- `PlaybackState.supportsSeek` for MediaRemote is assigned in `MediaRemoteSource.publish()` (single choke point) from the scrubbing-supported flag. Publishing from `tick()` without it once clobbered a correct `false` to nil within 2 s and made non-seekable players draggable again.

## Waveform peaks and precompute

- Seek bar styles: Flat (default slider), Waveform (seamless smoothed envelope), Blocks (dense mirrored bars). Display scaling normalizes by track peak (gain capped at 4x) with a square-root expansion; raw peaks are never mutated.
- Precomputed peaks scan every frame in each bucket, mapping frames proportionally so non-divisible lengths still fill the last buckets; session-recorded peaks only raise buckets as audio plays.
- Two peak sources, in priority order: (1) precomputed by decoding a real file/stream, (2) session-recorded peaks from the spectrum tap while audio actually plays. Unplayed sections of (2) stay flat — that is honest, not a bug.
- `SpectrumAnalyzer.preparePrecompute(trackKey:path:)` runs on track changes from both AppDelegate state observation and the popover loop, deduped by track+path, decoded on a detached utility-priority task.
- Central resolver `WaveformBuckets.resolveFile`: absolute existing path wins; relative names are tried under the mpd.conf `music_directory`, every mounted volume (`/Volumes/<vol>` and `<vol>/Music`), `~/Music`, `~/Movies`, `~/Downloads`, then a Spotlight `mdfind -name` basename fallback (duration-matched when multiple hits). `http/https` paths go through `decodePeaks(url:)` (Plexamp stream URLs). No hit = session peaks. Never guess sibling cover/art files.
- Sources set `Track.localPath` only for real paths/URLs they obtained (mpv/IINA metadata path, VLC leaf URI, Kodi item file, MPD file resolved against the discovered music directory for local hosts, Music/Swinsian location, Beefweb %path%, JRiver Filename, Plexamp PMS stream URL). Remote/streamed-only sources leave it nil.

## Visualizers

Styles: Spectrum, Retro, Wave, Mirror, Orbit, Scope, Aurora, Lava Lamp, Fireflies, Vinyl, Helix, Shell, Orb. All are cases in `MenuBarVisualizerPainter`'s draw switch plus a `canvasWidth` entry; Settings pickers iterate `VisualizerStyle.allCases` minus hidden styles. Spectrum bands are sampled across bars with linear interpolation via `VisualizerGeometry.sample`; Scope drives X from low bands and Y from high bands via `VisualizerGeometry.scopeAverages`, keeping the middle level in the low half for odd bar counts. FFT analysis normalizes amplitudes with a Hann window matching short buffer length, and band bin ranges partition the bins without overlap.

- Orbit: wide ellipse filling its footprint (rx from width, ry from height), tapered solar-flare spikes at two points per arc, length driven by band level, clamped at the ellipse edge.
- Helix: two phase-opposed sine strands scrolling continuously; rungs must travel in the same direction as the strands (subtract travel, wrap fraction).
- Shell: fractal spiral that contracts into its core and is reborn (beat-driven), echoed smaller inside itself, tapered smooth ends, elliptical footprint. Renamed from Ouroboros; raw value stays `ouroboros`.
- Orb: rainbow latitude rings flowing pole to pole with a squash beat; `VisualizerGeometry.orbRing` clamps each ring and its vertical offset inside the canvas.
- Pulsar: **hidden and labelled unfinished in code and Model comments.** Pickers filter it out; a persisted `pulsar` setting parses to Spectrum. The draw code is dormant. Do not re-enable until it matches the Plexamp Unknown Pleasures reference (thin stacked contours, one central peak, flat tails, travelling ridge) at menu bar size.

## Settings model

`AppSettings` is `@MainActor ObservableObject`. Every persisted setting is one property:

```swift
@UserDefault("key", default: value) var x: T
```

The `UserDefault` wrapper reads and writes `UserDefaults`, sends `objectWillChange` and republishes through Combine. A setting with a legacy key, a parsed list or a clamped value passes custom `read`/`write` closures; a parse fallback always covers a missing or invalid stored value.

`hiddenPopoverControls` is the one list-valued setting: absent key means the fresh-install hidden set `[.skipBack, .skipForward, .stop]` (basic transport only). Existing installs keep their saved choice. Source priority parsing appends any missing `SourceID` cases so new sources slot in without breaking saved orders.

## Wiring checklist for a new source

1. `Model.SourceID` case + `displayName` + `symbolName` (unique SF Symbol).
2. `Sources/<Name>Source.swift` with a pure Wire enum; Keychain file if it needs credentials.
3. `Settings`: `@UserDefault` property(ies) with key and default (custom read/write for server-specific parsing), `parsePriority` fallback append.
4. `Coordinator`: `sourcePriority` default append, `activeSourceBundleID` case (or nil group), recompute visible-filter case.
5. `AppDelegate`: config var, `observeSettings` sink(s) (enabled toggles dropFirst; config strings debounced 800 ms — never merge publishers of different element types), `SourceReconciler` attach/detach block mirroring the MPD config-string pattern (port 0 clamps to the default). Enabled state lives in `AppSettings.isSourceEnabled`.
6. `AppleScriptSource.readScript` case returning `""` for non-AppleScript sources.
7. `SettingsView`: section header, toggle, fields/password Save (draft `@State` loaded in `onAppear`), `sourceError(.x)`, copy-diagnostics line.
8. `docs/SOURCES.md` row, README bullet, CHANGELOG bullet.
9. Wire unit tests with fixtures (fake tokens only), then `make test`.