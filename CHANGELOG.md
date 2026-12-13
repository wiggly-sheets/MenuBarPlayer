# Changelog

All notable changes to MenuBarPlayer are documented here.

## [Unreleased]

## [0.1.0] - 2026-12-13

### Added

- Menu bar item with freely combinable elements: cover art, track title (four layouts, optional scrolling marquee), transport controls and a live audio visualizer; with everything off it shows a waveform symbol.
- Playback coordinator with session priority: a playing source wins over a paused one, the newest update wins a tie, and transport commands reach only the active source.
- Sources: Spotify and Apple Music via AppleScript, and any MPD server over TCP.
- Popover with artwork, spectrum visualizer, seek bar and transport controls.
- Live spectrum from a CoreAudio process tap of the system output mix, with an animated waveform fallback when the tap is unavailable.
- Optional auto-hide of the menu bar item when no track is loaded.
- MediaRemote is deliberately not a source: Apple gated read access in macOS 15.4 and the daemon no longer answers third-party requests (verified on macOS 27.2.1). The coordinator stays source-agnostic so a working route can be added later.
