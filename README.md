# MenuBarPlayer

A native macOS menu bar player. It shows what is playing in any app that
publishes to the system Now Playing session (Plexamp, IINA, VLC, QuickTime,
browsers, Apple Music), in Spotify, or on an MPD server, right in the menu
bar, with cover art, a scrolling
title, transport controls and a live audio visualizer. Click the item for a
popover with artwork, a spectrum and a seek bar.

## Install

With the wiggly-sheets tap:

```sh
brew tap wiggly-sheets/homebrew-tap
brew trust wiggly-sheets/homebrew-tap
brew install --cask menubarplayer
```

Or download the DMG for your architecture from the
[latest release](https://github.com/wiggly-sheets/MenuBarPlayer/releases) and
drag MenuBarPlayer.app into Applications. Builds are ad-hoc signed and not
notarized; on first launch, right-click the app and choose Open (or approve it
in System Settings > Privacy & Security).

On first launch, macOS asks for automation permission the first time
MenuBarPlayer controls Spotify or Music. Approve it once.

## Menu bar item

Every element can be switched on or off in Settings, in any combination:

- cover art (Spotify provides artwork; other sources fall back to a note)
- track title — Title — Artist, Artist — Title, title only, or artist only,
  with optional scrolling marquee for long titles
- transport controls (previous, play/pause, next)
- audio visualizer — a live spectrum from the system output mix, or an
  animated waveform (notch-player style) when the spectrum tap is unavailable

With everything off the item shows a small waveform symbol. Optionally, the
item hides itself when no track is loaded; reopen MenuBarPlayer from Finder
to reach Settings while it is hidden.

## Sources

- **System Now Playing**: every app that publishes to the macOS Now Playing
  session (Plexamp, IINA, VLC, QuickTime, browsers, Apple Music and more),
  read live through a bundled helper (see below).
- **Spotify** and **Apple Music** via AppleScript (polled every 2 seconds).
  Spotify is located natively by bundle identifier or known install paths;
  a Finder picker appears only if that fails, and the choice is remembered
  (or pick it any time with “Choose Spotify.app…” in Settings).
- **MPD** over TCP (polls every 2 seconds, keeps one connection and
  reconnects automatically). Set host and port in Settings; default is
  `127.0.0.1:6600`.
- **mpv** over its IPC unix socket (Settings > Sources). Start mpv with
  `--input-ipc-server=<path>` and set the same path in Settings. Queue
  browsing with click-to-jump, shuffle and repeat (including repeat one).
- **VLC** over its HTTP web interface (Settings > Sources). Enable the web
  interface in VLC, then set host, port and password in Settings (password
  stored in Keychain). Same control set: queue with click-to-jump, shuffle
  and repeat (including repeat one).
- **Jellyfin** over its HTTP API (Settings > Sources): set the server URL
  and an access token (created in Jellyfin). Now playing, shuffle, repeat
  and queue browsing; queue rows are display-only because Jellyfin cannot
  jump to a queue position.
- **Plexamp** over its Companion API on this Mac (127.0.0.1:32500, no token):
  now playing, shuffle, repeat and queue with click-to-jump. Queue details
  are read from Plexamp's local PlayQueue file.
- **IINA** over the mpv IPC socket (Settings > Sources): same control set
  and queue as mpv. Enable the socket in IINA Preferences > Advanced with
  the mpv option --input-ipc-server.
- **Swinsian** over AppleScript (Settings > Sources): now playing, shuffle,
  repeat and playback-queue browsing (display-only; Swinsian has no clean
  jump-to-queue-item command).
- **Kodi** over its JSON-RPC HTTP interface (Settings > Sources): queue
  with click-to-jump, shuffle and repeat. Enable remote control over HTTP
  in Kodi and set host, port, username and password in Settings.
- **JRiver** over its MCWS web interface (Settings > Sources): now playing,
  shuffle, repeat and queue browsing (display-only; JRiver has no verified
  jump-to-queue-item endpoint). Enable Media Network in JRiver and set host,
  port and credentials in Settings.
- **Beefweb** (Settings > Sources) over the Beefweb plugin's HTTP API for foobar2000 or DeaDBeeF:
  queue with click-to-jump, shuffle and repeat. Beefweb holds shuffle and
  repeat in a single mode, so only one shows at a time. Upstream has no
  released macOS foobar2000 build yet, so the app bundles a build of
  upstream master (MIT licensed) and Settings > Sources > Beefweb has an
  install button that copies it into foobar2000's user-components folder;
  restart foobar2000 afterwards. DeaDBeeF on macOS ships its own plugin.

- **Lyrion** (Settings > Sources) over the Lyrion Media Server JSON-RPC API:
  queue with click-to-jump, shuffle and repeat (including repeat one) for any
  connected player such as Squeezelite. Set host and port in Settings.

- **Emby** (Settings > Sources) over the Emby server API: queue browsing
  (display-only), shuffle and repeat including repeat-one. Paste an API key
  from Dashboard > Advanced > Security and the server URL in Settings.

A playback coordinator picks the active session: a playing source wins over a
paused one, a paused one over a stopped one, and the newest update wins a
tie. Transport controls always talk to the active source.

Apple gated direct MediaRemote reads in macOS 15.4
(`com.apple.mediaremote.now-playing-read-access`). The Now Playing source
works around that gate with the bundled
[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) helper
(BSD 3-Clause, vendored under `Vendor/mediaremote-adapter`, built by cmake
into the app bundle): `/usr/bin/perl` carries the entitlement the daemon
still honours, and the helper streams now-playing information back as JSON
and sends transport commands. Verified live on macOS 27.2.1 against Plexamp;
IINA, VLC, QuickTime and browsers publish to the same session.

MPD cover art and volume, and lyrics are out of scope for now.

## Build

```sh
make test    # changelog check + unit tests
make run     # build and launch from /Applications
make app     # arm64 + x86_64 bundles in dist/
make dmg     # disk images in release/
make icon    # regenerate Resources/AppIcon.icns
make         # list every target
```

Requires Xcode 27 / the macOS 26 SDK (SwiftPM, no Xcode project). Releases
follow the shared wiggly-sheets contract: `make release VERSION=x.y.z` bumps
the changelog, tests, builds and verifies both DMGs, commits and tags
locally; pushing the tag publishes the GitHub release.

## License

MIT. See [LICENSE](LICENSE). The vendored Now Playing helper
(`Vendor/mediaremote-adapter`) is BSD 3-Clause by Jonas van den Berg and
contributors; see `Vendor/mediaremote-adapter/LICENSE`. The menu-bar composition ideas (resizable status
item, marquee title, appearance settings) follow
[Tuneful-mac](https://github.com/bubudrc/Tuneful-mac) by bubudrc (MIT).
