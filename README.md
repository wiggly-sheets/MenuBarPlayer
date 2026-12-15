<div align="center">

  <img src="Assets/icon.png" width="128" alt="MenuBarPlayer app icon" />

  <h1>MenuBarPlayer</h1>

  <p><b>Your music, in the menu bar.</b></p>

  <p>
    See what is playing in any app, control it without switching apps,<br/>
    and watch it move. Native, lightweight, and open source.
  </p>

<p>
  <a href="https://github.com/wiggly-sheets/MenuBarPlayer/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/wiggly-sheets/MenuBarPlayer/ci.yml?branch=main&label=build" alt="Build status" /></a>
  <a href="https://github.com/wiggly-sheets/MenuBarPlayer/blob/main/LICENSE"><img src="https://img.shields.io/github/license/wiggly-sheets/MenuBarPlayer?color=blue" alt="License: MIT" /></a>
  <a href="https://github.com/wiggly-sheets/MenuBarPlayer/releases/latest"><img src="https://img.shields.io/github/v/release/wiggly-sheets/MenuBarPlayer?label=latest&color=red" alt="Latest release" /></a>
  <a href="https://github.com/wiggly-sheets/MenuBarPlayer/releases"><img src="https://img.shields.io/github/downloads/wiggly-sheets/MenuBarPlayer/total?label=downloads&color=orange" alt="Total downloads" /></a>
  <a href="https://github.com/wiggly-sheets/MenuBarPlayer/stargazers"><img src="https://img.shields.io/github/stars/wiggly-sheets/MenuBarPlayer?color=yellow" alt="GitHub stars" /></a>
</p>

  <p>
    <a href="https://github.com/wiggly-sheets/MenuBarPlayer/releases/latest"><b>Download</b></a>
    &nbsp;·&nbsp;
    <a href="#installation">Install guide</a>
    &nbsp;·&nbsp;
    <a href="#build-from-source">Build from source</a>
    &nbsp;·&nbsp;
    <a href="#security">Security</a>
  </p>

</div>

---

MenuBarPlayer puts a live now-playing readout in your macOS menu bar: cover art, a scrolling title, transport controls, and an audio visualizer driven by the real system output. Click it for a popover with artwork, a seek bar, volume, output-device and source pickers, and your queue.

It works with the system Now Playing session (Plexamp, IINA, VLC, QuickTime, browsers, Apple Music) and with 14 other sources, from Spotify and MPD to Jellyfin, Kodi, mpv, and foobar2000 via Beefweb.

> [!NOTE]
> Passwords and tokens are stored only in your macOS Keychain and are never logged. MenuBarPlayer talks only to the players and servers you enable, on your Mac or your local network.

You do not need to configure anything to get the basics: install it, and whatever is already publishing to Now Playing shows up. Turn sources on in Settings > Sources only for the players you use.

---

## Features

### Menu bar

Every element can be switched on or off in Settings, in any combination:

- **Cover art** — from the active source when it can provide it
- **Track title** — Title — Artist, Artist — Title, title only, or artist only, with an optional scrolling marquee for long titles
- **Title width, font, and size** — slider width, pick a family (System, Menlo, Helvetica Neue, Avenir Next, Georgia, Palatino, Courier New) and a size from 9 to 18 pt
- **Transport controls** — previous, play/pause, and next by default; skip back/forward 10 seconds, shuffle, repeat, Up Next, and Stop are optional in Settings > Popover
- **Visualizers** — Spectrum (default), Retro, Wave, Mirror, Orbit, Scope, Aurora, Lava Lamp, Fireflies, Vinyl, Helix, Shell, and Orb, all driven by the live spectrum tap and paused when nothing plays
- **Paused display** — keep the item normal, grey it out, show the app icon, or hide it while paused
- **Scroll to change volume** over the menu bar item (Settings > Behavior, on by default)
- **Click action** — open the popover, play/pause, or open the source app (Settings > Behavior)
- **Right-click menu** — Play/Pause, Next/Previous, source and output-device pickers, and a sleep timer (15/30/60 minutes or end of track)
- **Track-change notifications** with album cover when artwork is available (Settings > Behavior)

With everything off, the item shows a small waveform symbol. If the item hides itself when idle, reopen MenuBarPlayer from Finder or Launchpad to reach Settings.

### Popover and transport

- Large artwork, spectrum visualizer, and a hierarchical title / artist / album readout
- Play/pause, previous, next, and these optional controls (Settings > Popover, drag to reorder):
  - **Skip back / forward 10 seconds** (hidden by default for a basic fresh install)
  - **Shuffle** and **Repeat** (off / all / one), shown only when the active source reports them
  - **Up Next** — the queue panel for sources that expose a queue; rows jump to that item only where the player supports it
  - **Stop** (hidden by default) — stops where the source has a native stop, pauses where it does not
- **Seek bar styles** (Settings > Popover): Flat slider, Waveform (a seamless smoothed envelope), or Blocks (dense mirrored bars). Dragging a seekable source holds the dropped position until the player confirms; on sources that cannot seek, the bar simply does not react to clicks.
- **Precomputed waveform peaks:** when a source provides a real local file or a stream URL, peaks are decoded in the background before playback reaches them. Unplayed sections stay flat for session-recorded peaks, and nothing is ever faked.
- **System volume slider** that stays where you drop it, plus an output-device picker
- **Source picker** in the popover: pin the source you want, or let automatic priority win

### Sources

Automatic mode picks the active session for you: a playing source wins over a paused one, a paused one over stopped, and the newest update wins a tie. Set an explicit priority order in Settings > Sources, or pin a source in the popover. Transport always talks to the active source.

- **System Now Playing** — every app that publishes to the macOS Now Playing session (Plexamp, IINA, VLC, QuickTime, browsers, Apple Music, and more), read live through a bundled helper. Queue jump works only for players that advertise it (Apple Music does); other players show queue rows read-only.
- **Spotify** and **Apple Music** via AppleScript (polled every 2 seconds). Spotify is located by bundle identifier or known install paths, with a Finder picker only if that fails. These sources do not expose a queue, so Up Next stays unavailable here; shuffle and repeat work.
- **MPD** over TCP — full control: queue with click-to-jump, shuffle, repeat and repeat-one (via MPD single mode), stop, cover art via MPD's album-art protocol, and waveform precompute for files on this Mac. Host, port, and optional password (Keychain) in Settings.
- **mpv** over its IPC socket — queue with click-to-jump, shuffle, repeat and repeat-one, stop, embedded cover art. Start mpv with `--input-ipc-server=<path>` and set the same path in Settings.
- **IINA** over the mpv IPC socket — same control set as mpv. Enable it in IINA Preferences > Advanced with the mpv option `--input-ipc-server`, then set the path in Settings.
- **VLC** over its HTTP web interface — queue with click-to-jump, shuffle, repeat and repeat-one, stop, and cover art from file tags. Enable the web interface in VLC, then set host, port, and password in Settings.
- **Jellyfin** over its API — now playing, shuffle, repeat (including repeat-one), queue browsing, stop, and cover art. Queue rows are display-only because Jellyfin cannot jump to a queue position. Paste an access token in Settings.
- **Emby** over its API — now playing, shuffle, repeat (including repeat-one), queue browsing, stop, and cover art. Queue rows are display-only. Paste an API key (Dashboard > Advanced > Security) and the server URL in Settings.
- **Plexamp** over its Companion API on this Mac (127.0.0.1:32500, no Companion token) — now playing, queue with click-to-jump, repeat, stop, and cover art. Queue details come from Plexamp's local PlayQueue file. Two honest limits: the desktop player ignores shuffle writes (queues cannot shuffle, only playlists can), and cover art needs your Plex server token (Settings > Sources > Plexamp, stored in Keychain). Waveform peaks pre-populate from the resolved stream URL.
- **Swinsian** over AppleScript — now playing, shuffle, repeat including repeat-one, stop, and queue browsing (display-only; Swinsian has no clean jump-to-queue-item command).
- **Kodi** over JSON-RPC — queue with click-to-jump, shuffle, repeat, seek, and cover art. Enable remote control over HTTP in Kodi and set host, port, username, and password in Settings. (No true stop; Stop pauses.)
- **JRiver** over MCWS — now playing, shuffle, repeat, seek, stop, queue browsing (display-only; no verified jump endpoint), and cover art where the server exposes it. Enable Media Network in JRiver and set host, port, and credentials in Settings.
- **Beefweb (foobar2000 / DeaDBeeF)** over the Beefweb plugin HTTP API — queue with click-to-jump, shuffle and repeat. Beefweb holds shuffle and repeat in a single mode, so only one shows at a time. Upstream has no released macOS foobar2000 build yet, so the app bundles a build of upstream master (MIT) with an install button in Settings > Sources > Beefweb; restart foobar2000 afterwards. DeaDBeeF on macOS ships its own plugin build.
- **Lyrion** (Lyrion Media Server, formerly Logitech Media Server) over JSON-RPC — queue with click-to-jump, shuffle, repeat and repeat-one, stop, and cover art from the LMS cover service, for any connected player such as Squeezelite. Set host and port in Settings.

Details, per-source settings, and known limits are documented in [docs/SOURCES.md](docs/SOURCES.md).

### Shortcuts and notifications

- **Global hotkeys** for play/pause, next, and previous, configured in the Hotkeys settings tab
- **Popover shortcut** to toggle the popover from anywhere
- **Track-change notifications** (optional) with cover art when available

### More

- **Sleep timer** in the right-click menu: pause after 15/30/60 minutes or at the end of the track
- **Output device picker** in the popover and the right-click menu
- **Diagnostics copy button** in Settings for bug reports

---

## Download

<div align="center">

<a href="https://github.com/wiggly-sheets/MenuBarPlayer/releases/latest"><img src="https://img.shields.io/badge/download-MenuBarPlayer-2EA043?style=flat&logo=apple&logoColor=white" alt="Download MenuBarPlayer" /></a>

</div>

---

## Installation

Two ways: Homebrew, or download a DMG directly. Both install the same app.

### Install with Homebrew

```bash
brew tap wiggly-sheets/homebrew-tap
brew trust wiggly-sheets/homebrew-tap
brew install --cask menubarplayer
```

### Install manually

#### Step 1: Download

Download the DMG for your architecture (Apple silicon or Intel) from the [latest release](https://github.com/wiggly-sheets/MenuBarPlayer/releases/latest).

#### Step 2: Verify your download (optional but recommended)

Each release includes `checksums.txt`. Download it into the same folder as the DMG, then in Terminal:

```bash
cd ~/Downloads
shasum -a 256 -c checksums.txt
```

A result ending in `OK` means the file matches the published release.

#### Step 3: Install

Open the DMG and drag MenuBarPlayer.app into Applications.

#### Step 4: Open MenuBarPlayer

Builds are ad-hoc signed and not notarized. On first launch, right-click the app and choose **Open** (or approve it in System Settings > Privacy & Security).

#### Step 5: Allow automation (only if you use Spotify or Apple Music)

On first launch, macOS asks for automation permission the first time MenuBarPlayer controls Spotify or Music. Approve it once. No other source needs it.

---

## Updating

### With Homebrew

```bash
brew upgrade --cask menubarplayer
```

### Manual DMG installs

Download the new DMG, verify its checksum as above, and replace the app in Applications. Your settings, pinned source, and Keychain credentials are preserved.

---

## Build from source

### Prerequisites

- macOS with the macOS 26 SDK (Xcode 27). There is no Xcode project; the package is SwiftPM.
- `cmake` for the app targets (builds the bundled Now Playing helper): `brew install cmake`
- `create-dmg` for the DMG targets: `brew install create-dmg`

### Build and test

```bash
make test    # changelog check + unit tests (112 tests)
make run     # install to /Applications and launch
make app     # arm64 + x86_64 bundles in dist/
make dmg     # disk images in release/
make verify  # check both bundles: version, arch, icon, signature, contents
make icon    # regenerate Resources/AppIcon.icns
make         # list every target
```

### Release

Releases follow the shared wiggly-sheets contract:

```bash
make release VERSION=x.y.z   # bump changelog + VERSION, test, build, verify, commit, tag (local only)
git push origin main vX.Y.Z  # publishing the tag builds the DMGs and creates the GitHub release
```

`make release` never pushes. The pushed tag triggers `.github/workflows/release.yml`, which rebuilds and verifies both DMGs and publishes the GitHub release. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

---

## Requirements

- macOS 26 or later
- Automation permission is optional and only requested for the Spotify and Apple Music sources
- Each optional source (MPD, mpv/IINA socket, VLC web interface, Jellyfin, Emby, Plexamp, Swinsian, Kodi, JRiver, Beefweb, Lyrion) is off until you enable it in Settings > Sources

---

## Privacy

MenuBarPlayer is a local app. It has no account, no telemetry, and no cloud service.

- Playback state comes from apps on this Mac and from servers you explicitly enable (your MPD, Jellyfin/Emby, VLC, Kodi, JRiver, Lyrion servers, or players on your local network).
- Passwords and access tokens (MPD, VLC, Jellyfin, Emby, Kodi, JRiver, Plex) are stored in the macOS Keychain and never written to logs or settings files.
- Waveform precompute only decodes audio you already have locally or streams from servers you configured, and only to draw peaks.
- Nothing is uploaded anywhere by MenuBarPlayer itself.

---

## Security

> [!IMPORTANT]
> MenuBarPlayer is ad-hoc signed and not notarized. That is the honest tradeoff for a free open-source menu bar app: macOS Gatekeeper will ask you to approve the first launch. Verify downloads with `checksums.txt`, and only install builds from the official GitHub releases or the Homebrew tap above.

Other notes for the curious:

- The Now Playing source uses the bundled [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) helper (BSD 3-Clause, vendored under `Vendor/mediaremote-adapter`, built with cmake into the app bundle). Apple gated direct MediaRemote reads in macOS 15.4; the helper's perl launcher carries the entitlement the daemon still honours. See `Vendor/mediaremote-adapter/LICENSE`.
- The bundled Beefweb component for foobar2000 is built from upstream master (MIT, see `Vendor/beefweb/LICENSE`) because upstream has no released macOS build yet. Settings copies it into foobar2000's user-components folder only when you press its install button.
- Credentials live in Keychain items scoped to this app (`com.zm.menubarplayer.*` services). Deleting the app does not delete them; remove them in Keychain Access if you want them gone.

---

## License

MIT. See [LICENSE](LICENSE).

The vendored Now Playing helper (`Vendor/mediaremote-adapter`) is BSD 3-Clause by Jonas van den Berg and contributors; see `Vendor/mediaremote-adapter/LICENSE`. The bundled Beefweb component is MIT (see `Vendor/beefweb/LICENSE`). Menu-bar composition ideas (resizable status item, marquee title, appearance settings) follow [Tuneful-mac](https://github.com/bubudrc/Tuneful-mac) by bubudrc (MIT).

---

## Support

Found a bug or want a source added? Open an issue on [GitHub](https://github.com/wiggly-sheets/MenuBarPlayer/issues). For build and contribution notes, see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) and [docs/AGENTS.md](docs/AGENTS.md).

<div align="center">

Made with care for people who listen while they work.

</div>