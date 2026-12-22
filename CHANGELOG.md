# Changelog

All notable changes to MenuBarPlayer are documented here.

## [Unreleased]

## [2.2.2] - 2026-12-22

### Fixed

- Popover visualizer now adapts its tint and label colors to the popover's light or dark appearance, so the default tint is dark in a light glass popover while the menu bar keeps its correct color.

## [2.2.1] - 2026-12-22

### Fixed

- Popover visualizer now keeps its paused frame when the popover is closed and reopened.

## [2.2.0] - 2026-12-21

### Changed

- Popover visualizer controls now sit in a matching Visualizer section with Style, Color and Custom color.
- Popover accent now supports System, Album art or Custom color, and applies to shuffle/repeat controls too.

### Fixed

- Fixed two menu bar idle feedback loops: an artwork tint settings loop and a hidden text field in the marquee overlay that re-dirtied the status item during every snapshot, causing high CPU and memory use while idle.
- Paused visualizers now keep the frame they were showing and resume from that frame when playback starts again.
- Popover visualizer and seek bars now animate at 60 fps while playing instead of stepping slowly.
- Popover control buttons in Settings no longer show the blue focus box.
- Spectrum visualizers now normalize FFT amplitudes so full-scale audio fills the bands, including short analysis buffers, use a higher-resolution transform with contiguous non-overlapping bands, and interpolate bands smoothly across bars in both popover and menu bar. Scope now scales X and Y from low and high bands separately, keeps the middle bar for odd bar counts, and Orb fills its wide footprint without clipping.
- The menu bar visualizer now keeps the current frame's audio levels when reduced motion freezes playback.
- Precomputed seek bar waveforms now scan every frame in each bucket and distribute non-divisible lengths across the final buckets, so peaks inside long tracks are no longer missed.

## [2.1.0] - 2026-12-15

### Added

- Independently choose song title, artist and album in the menu bar title text (Settings > Menu Bar > Elements).
- Popover album art shrinks slightly while paused and expands when playback starts.

### Changed

- Menu bar title width now fits short titles and grows up to the configured maximum; long titles still scroll when enabled.
- Settings > Menu Bar is grouped into Elements, Title, Visualizer and When Paused sections.
- The menu bar title font uses the native macOS Fonts panel, so any installed font can be chosen.
- Lower CPU and memory use: visualizer and scrolling title render at 60fps only while playing, idle stops the spectrum tap and overlay drawing, timers use adaptive polling and tolerance, and the artwork cache is smaller and cleared when idle.

### Fixed

- The "When paused" menu bar display option now also applies while nothing is playing, and the greyed-out item (including the idle artwork placeholder) no longer flashes bright when switching Spaces.
- The MediaRemote stream no longer times out after 15 seconds without metadata changes, and brief stream gaps keep the last now-playing state instead of flickering.
- Fixed a leaked MediaRemote pipe handler that spun CPU after stream restarts.
- Base64 artwork data is no longer retained after decoding.
- The menu bar visualizer and scrolling title hide while Mission Control or Exposé is open, so they are not copied into Space thumbnails.
- Spotlight file lookup now times out after one second instead of hanging on a stuck search.

## [2.0.0] - 2026-12-15

### Added

- Helix, Shell and Orb menu bar visualizers: a continuously spinning DNA strand, a fractal Shell spiral that keeps collapsing into itself and being reborn (echoed smaller inside itself), and a morphing orb of rainbow rings flowing pole to pole.
- Popover song title is now larger than album and artist lines for a clearer hierarchy.
- Popover time display choice (Settings > Popover): elapsed, remaining countdown, or tap the time to toggle between them.
- Menu bar title width slider (Settings > Menu Bar).
- Menu bar title font and size (Settings > Menu Bar): pick a family (System, Menlo, Helvetica Neue, Avenir Next, Georgia, Palatino, Courier New) and a size from 9 to 18 pt. Defaults to System 13 pt, as before.
- Menu bar click action choice (Settings > Behavior): open popover, play/pause, or open the source app.
- Scrolling on the menu bar item changes system volume (Settings > Behavior, on by default).
- Expanded right-click menu on the menu bar item: Play/Pause, Next/Previous, Source and Output pickers, and a sleep timer (15/30/60 minutes or end of track).
- Optional track-change notifications (Settings > Behavior), with album cover when artwork is available.
- MPD server password stored in Keychain (Settings > Sources); leave blank for none.
- Global transport hotkeys (play/pause, next, previous) with a dedicated Hotkeys settings tab; the popover shortcut moved there from Behavior.
- Shuffle and repeat state from MPD, Spotify and Apple Music (Now Playing sources do not report it, so those controls stay disabled there).
- Popover transport controls are editable (Settings > Popover): choose which appear and drag to reorder. Adds Skip back/forward 10 seconds, Shuffle and Repeat controls. Shuffle, Repeat and Up Next start visible; existing installs keep their saved choice.
- Shuffle and repeat for Now Playing sources when the player reports them (state keys or toggle commands); controls stay disabled otherwise.
- Up next transport control opens the queue panel; MPD lists its playlist (picking a track jumps playback). Sources that can only list a queue (Now Playing) show rows that are not clickable instead of silently doing nothing.
- Now Playing queue reading for players that publish a playback queue (Apple Music, Podcasts); single-item sources like Plexamp show the queue as empty/unavailable. Now reads up to 100 items.
- Clicking a Now Playing queue row jumps playback to that item when the player supports it (Apple Music); other players keep rows display-only.
- mpv source (Settings > Sources) over its IPC socket: queue with click-to-jump, shuffle, repeat and repeat-one. Start mpv with `--input-ipc-server=<path>` and set the same socket path in Settings.
- VLC source (Settings > Sources) over its HTTP web interface: queue with click-to-jump, shuffle, repeat and repeat-one. Enable the web interface in VLC and set host, port and password in Settings.
- Jellyfin source (Settings > Sources) over the Jellyfin API: queue browsing, shuffle and repeat. Queue rows are display-only because Jellyfin cannot jump to a queue position. Create an access token in Jellyfin and paste it in Settings.
- Plexamp source (Settings > Sources) over the Companion API on this Mac: queue with click-to-jump, shuffle and repeat. Queue details are read from Plexamp's local PlayQueue file.
- IINA source (Settings > Sources) over the mpv IPC socket: queue with click-to-jump, shuffle, repeat and repeat-one. Enable the socket in IINA Preferences > Advanced (--input-ipc-server) and set its path in Settings.
- Swinsian source (Settings > Sources) over AppleScript: queue browsing (display-only), shuffle and repeat including repeat-one.
- Kodi source (Settings > Sources) over JSON-RPC: queue with click-to-jump, shuffle and repeat. Enable remote control over HTTP in Kodi and set host, port, username and password in Settings.
- JRiver source (Settings > Sources) over the MCWS web interface: queue browsing (display-only), shuffle and repeat. Enable Media Network in JRiver and set host, port and credentials in Settings.
- Beefweb source (Settings > Sources) for foobar2000 and DeaDBeeF over the plugin's HTTP API: queue with click-to-jump, shuffle and repeat. The app bundles a Beefweb build from upstream master (MIT) for foobar2000, with an install button in Settings > Sources that copies it into foobar2000's user-components folder; restart foobar2000 after installing.
- Lyrion source (Settings > Sources) for Lyrion Media Server players over JSON-RPC: queue with click-to-jump, shuffle, repeat and repeat-one. Set host and port in Settings.
- Emby source (Settings > Sources) over the Emby server API: queue browsing, shuffle and repeat including repeat-one. Paste an API key and server URL in Settings.
- Now Playing shuffle turns back on in the flavour the player last reported (albums vs tracks) instead of always forcing tracks.
- Queue availability is re-checked whenever the popover opens, so the Up Next button no longer depends on the last track change.
- Auto source priority list (Settings > Sources): in automatic mode the first source with a session wins, playing or paused. Pinning a source in the popover still overrides. Off by default; enable in Settings > Sources.
- Menu bar display while paused is configurable (Settings > Menu Bar): default, greyed out, app icon, or hidden.

- Orbit and Scope visualizer styles (Settings > Menu Bar and Settings > Popover), inspired by retro demo-scene effects: spinning radial tunnel bars and a Lissajous oscilloscope driven by the live spectrum.
- Aurora, Lava Lamp, Fireflies, Vinyl and Pulsar visualizer styles: gradient curtains, drifting metaballs, glowing fireflies, a spinning record, and stacked pulsar-scan lines in the style of the Unknown Pleasures cover, all driven by the live spectrum (Settings > Menu Bar and Settings > Popover).
- Seek bar style picker (Settings > Popover): Flat slider (default), Smooth waveform envelope, or Blocks. Waveform styles draw audio peaks recorded during this session's playback; sections not played yet stay flat until played through.
- Smooth waveform and Blocks seek bar styles now show peaks precomputed by decoding the local audio file when the source provides a path (mpv, IINA, VLC, Kodi and MPD on this Mac, Music, Swinsian, Beefweb); sources without a local file keep showing peaks recorded this session.
- Optional Stop button in the popover transport row (enable in Settings > Popover controls; hidden by default). Stops playback on sources with a native stop (MPD, mpv/IINA, VLC, Jellyfin, Emby, JRiver, Lyrion, Music, Swinsian, Plexamp, Beefweb); pauses where no stop exists (Spotify, Kodi, Now Playing players without a stop command).
### Removed

- Pulsar visualizer hidden from the style pickers until it can match the reference properly.

### Fixed

- Helix rungs now travel with the strands instead of scrolling the opposite way.
- Shell visualizer now fills a wider elliptical footprint so it renders larger in the menu bar.
- Seek bar thumb now stays at the clicked position until the player confirms the seek, instead of bouncing back to the old position and jumping forward again.
- Orbit solar flares are now tapered spikes jutting off every arc, length driven by each band.
- Shell visualizer spreads wider and coils/uncoils smoothly with a tapered end instead of a head, and Helix strands swing taller so they read easier.
- Seek bar ignores clicks entirely on sources that cannot seek, and volume stays where dropped on both the slider and popover drag paths.
- Seek bar no longer reacts at all on sources that cannot seek; it only springs back on release where scrubbing works.
- Seek bar drag now springs back to the playing position on release for every seek-capable source, like Now Playing scrubbing.
- Volume slider now stays where dropped instead of snapping back before the system volume settles.
- Seek controls disable honestly when the player cannot scrub (e.g. Now Playing without scrub support); skip back/forward buttons stay opt-in via Settings controls.
- Waveform pre-population now works when Now Playing wins arbitration: the local file or stream path is borrowed from another source reporting the same track (e.g. Plexamp).
- Orbit now fills its wider footprint as an ellipse so it actually renders larger in the menu bar.
- Orbit fills more of the menu bar with longer, thicker solar flares.
- Settings > Sources is now grouped into headed sections per source, and the priority list shows every source without clipping.
- Pulsar contours now travel and undulate with the music instead of holding a fixed shape.
- Plexamp cover art can now use your own Plex server token (Settings > Sources > Plexamp, stored in Keychain) when the token Plexamp keeps locally is rejected by the server.
- Plexamp cover art now uses the album path instead of the artist photo Plexamp tags as art.
- Plexamp tracks now pre-populate waveform peaks by resolving the server stream URL and decoding it.
- Seek bar styles swapped: Waveform uses the original seamless smoothed envelope and Blocks uses dense mirrored bars.
- Pulsar now moves with the music: wider live gain and shoulder modulation plus a slow horizontal drift, while the centre peak stays tallest.
- Apple Music (and any source without its own art URL) now borrows cover art from another source reporting the same track, e.g. Now Playing, so the cover shows even when the AppleScript source wins.
- Pulsar now draws stacked jagged contour lines with a single central peak, flat edge tails, subtle row-by-row ridge travel and thinner evenly spaced strokes, instead of smooth clipped humps.
- VLC, Lyrion, JRiver and mpv/IINA now show cover art where the player exposes it (VLC meta art URL, Lyrion cover service, JRiver artwork endpoint, embedded art decoded from local files for mpv/IINA).
- Plexamp now shows cover art when it is the active source: the artwork URL is built from the entry art path, the server address in the timeline, and the user's token read at runtime from Plexamp storage.
- Jellyfin, Emby and Kodi now show cover art: Jellyfin/Emby build the primary-image URL from the item id and the stored access token, and Kodi decodes the thumb returned by Player.GetItem.
- Seek bar styles swapped: Blocks now draws the dense mirrored bars, and Waveform (renamed from Smooth waveform) draws a seamless smoothed envelope with no blockiness or separation.
- Local file paths for waveform precompute are now resolved centrally (configured music folders, mounted volumes, home folders, Spotlight fallback), so relative-path sources populate the full waveform without source-specific hardcoding.
- Waveform seek bar styles now draw dense mirrored bars like the reference player, and peaks pre-populate from the local file on track change for every source that provides a path (including MPD relative paths resolved via the mpd.conf music_directory or mounted volumes, and JRiver filenames).
- Orbit ring is larger, Pulsar rows are taller and denser, Lava Lamp droplets drift further with stronger rims, and Vinyl no longer clips at top and bottom.
- Pulsar rebuilt as stacked level contours with upward-only displacement and amplitude growing toward the top rows, matching the reference contour stack instead of ripple scribbles.

- Vinyl tonearm now holds still at a fixed rest position while the record spins beneath it, instead of sweeping and changing length with the rotation.
- Orbit ring gained solar flare spikes that jut outward with each band's level, and Lava Lamp blobs are now distinct sizes and speeds with rim outlines so individual blobs read clearly while drifting.
- Waveform seek bar styles and the Wave visualizer now scale peaks properly: track-level normalization with a capped gain boost plus sqrt perceptual expansion, so quiet tracks fill the bar instead of rendering flat. Raw recorded peaks are unchanged.
- Vinyl gained a tonearm whose needle rides the record surface, Lava Lamp now drifts on slow constant speeds, Orbit is a plain turning segmented circle ring, and Pulsar rows now grow in amplitude toward the top like the reference contour stack.
- Reworked new menu bar visualizers after hands-on testing: Orbit and Vinyl are larger, Scope no longer jumps, Aurora is flipped and larger, Lava Lamp motion is smooth, Pulsar draws far fewer, thinner lines so the contour stack stays readable at menu bar size.
- Orbit is larger and more defined, Scope is larger, and Lava Lamp is slower and calmer after further hands-on testing.
- Vinyl is larger with full groove rings and a single sheen arc instead of staggered partial arcs, and Pulsar has taller, bolder contour lines.
- Auto priority list rows grey out while the priority toggle is off.
- Queue button now opens an Up Next page inside the popover instead of a context menu.
- Settings reorder lists sized to their rows, no dead space at the bottom.
- Queue panel no longer leaves the popover dead after closing: page state resets on dismiss, resize waits for layout, and stale queue-row frames no longer swallow clicks.
- MPD queue list parses real playlistinfo output (file-first groups, Pos field) so upcoming tracks actually show.
- Queue button greys out unless the current player can actually show a queue (e.g. Plexamp); an attached-but-idle MPD no longer enables it.
- Popover controls row: click a chip to show/hide it, drag chips to reorder (greyed when hidden).
- Popover transport row scales down so all controls fit when many are enabled.
- Queue panel shows shuffle/repeat mode icons on the current track row.
- MPD repeat-one now enables repeat as well as single, so the current track actually loops at song end (manual skip still advances, by MPD design).
- Spotify and Apple Music scripts time out after 5 seconds instead of wedging the source queue when an app hangs.
- MediaRemote helper process is terminated when its source is deallocated.
- Menu bar visualizer no longer redraws continuously while paused, cutting idle CPU use.
- Duplicate popover footer menus removed; the working AppKit menus remain.
- Custom accent and visualizer colors adapt to light and dark appearance.
- Apple Music shuffle state now reads correctly (the shuffle enabled property).
- Up Next panel captions note shuffle and repeat-one state for MPD.
- Settings now use the standard SwiftUI Settings scene.
- MPD repeat-one now suspends consume mode while looping and restores it after, since consume deletes the looping song from the playlist.
- MPD consume suspension now follows the server's repeat-single state on every poll, so repeat-one set before an app update (or by another client) loops instead of deleting the track.
- MPD consume suspend now persists across app restarts and respects manual consume changes while looping.
- Popover controls editor is now a horizontal row: drag to reorder like the popover, click to show/hide (greyed when hidden).

## [1.1.0] - 2026-12-14

### Added

- Spectrum and Mirror bars keep a solid base that stays put while playing instead of collapsing toward nothing.
- Visualizer color choice in Settings: white (default), cover-art dominant color, accent color, or a custom color. Applies to Spectrum, Mirror and Wave; Retro keeps its segment colors.
- Visualizer style and color are now set separately for the menu bar and the popover; popover visualizer controls live in Settings > Popover.
- Now Playing is the primary route for Spotify and Apple Music playback; a per-app session only surfaces when Now Playing has no session for that app. Settings > Sources lists just Now Playing, Spotify, Apple Music and MPD.
- Spotify location picker in Settings > Sources appears only when Spotify.app cannot be found automatically.
- Hovering the menu bar item shows a simple one-line Song — Album — Artist hover label (full text, never wrapped or truncated) when the track title is not shown in the menu bar.
- Settings are now tabbed (Behavior, Menu Bar, Popover, Sources) with a top tab bar instead of one long scrolling screen.
- Popover track line now reads song in large text, album in medium text below it, artist in smallest text below that (album omitted when the source provides none).
- Optional scrolling song title in the popover (Settings > Popover): long titles scroll instead of truncating at the end when turned on.
- Copy diagnostics button in Settings > Sources for bug reports.
- MPD cover art fetched from the server (embedded tags or album-folder image) and shown like other sources.

### Fixed

- Smoother popover sliders that track the pointer while dragging: progress and volume thumbs now follow the drag directly instead of jumping on release or fighting the position poll.
- Clicking the speaker icon in the popover mutes to zero and clicking again restores the previous level.
- Design polish: popover text uses semantic text styles, footer icon buttons get full 28pt hit areas, and the Settings window uses the standard 520pt width.
- Visualizers are smoother and more responsive (faster spectrum updates, 60fps rendering), and the Retro style is now a bottom-up LED stack with a peak-hold bump per band.
- Launch at login toggle in Settings > Behavior (via SMAppService).
- Hide-menu-bar-item toggle in Settings > Behavior, plus a recordable global shortcut (default Control-Option-Command-Space) that shows or hides the popover even when the menu bar item is hidden; the popover anchors to the top-right of the screen in that case.
- Apple Music fallback sessions now include the album name.
- Fixed settings migration for the older shared visualizer toggle, launch-at-login refresh after approval prompts, and a pinned source staying selected after it is turned off.
- Sources now stop cleanly on quit, stale Now Playing sessions expire, MPD errors surface instead of looking like success, and the spectrum tap follows output-device switches. Popover and menu bar controls gained accessibility labels and honor Reduce Motion.
- The popover output picker no longer lists the app's own spectrum capture device.
- Clicking outside the popover now closes it.


## [1.0.0] - 2026-12-14

### Added

- Source switch in the popover footer: pin the active session to one source or return to automatic priority. The choice is remembered.
- System volume slider in the popover, like the Apple Music popup.
- Per-device output icons matched by name (AirPods Pro/Max, Beats, HomePod, MacBook, iMac, Mac mini), with transport-type fallback in the popover footer (AirPods, speakers, wired headphones): changes the system default output, like the Control Center sound picker.
- Popover material choice in Settings: Liquid Glass (system default), older Translucent frosted material, or Solid.
- Clicking cover art in the popover opens the app the audio comes from (bundle id travels with the session state; MPD has no app, so its cover does nothing). In the menu bar, cover and title clicks open the popover instead.
- Menu bar cover and title clicks open the popover, transport buttons keep their own actions, and the popover footer uses Settings (gear) and Quit (power) symbol buttons.
- Settings explanations moved from caption blurbs to tooltips on the toggles they describe.
- Adaptive tint (Settings > Popover): for the Translucent and Solid materials, the popover surface is tinted from the current cover art. Liquid Glass ignores the tint.
- Adaptive tint from the cover art now works on Liquid Glass and Translucent popovers too (was Translucent/Solid only)
- Visualizer styles in Settings: Spectrum bars, Retro segmented LED columns, Wave, or Mirror, shown in the popover and (small) in the menu bar.
- Popover footer is stacked — source menu on one row, output device menu on its own row — so neither label is truncated at popover width.
- Accent color for the popover sliders: follows the macOS system accent by default, or a custom color chosen in Settings > Popover.
- Menu bar and popover have separate visualizer toggles in Settings; the chosen visualizer style applies to whichever is on.

### Fixed

- Cover art from System Now Playing apps (Plexamp, IINA, VLC) now shows: the synthetic artwork URL contained raw `|` separators, which made `URL(string:)` return nil and silently dropped every inline cover.
- Apple Music no longer reports "isn't responding (error -1728)" while idle: POSIX-file app references throw -1728 until the app runs, so targets are now bundle-id references behind an in-process running check, and a missing current track reads as stopped.
- Menu bar transport buttons now receive clicks: the status button action was swallowing them (any click toggled the popover instead). The button carries no action now; background taps toggle the popover and a right-click menu offers Settings and Quit.
- Popover footer buttons (Settings gear, Quit power, source and output menus) now respond: hit-testing flipped Y against the container height captured before the volume row appeared, so footer frames sat outside the tested range. Y now flips by the reported root height and the container resizes with the content.
- Playback position stays steady for apps that publish no elapsed time (Plexamp): the Now Playing source carries the position forward monotonically instead of snapping back toward zero on every stream update, and the popover interpolates between updates.
- Seeking is ignored for apps that report no scrubbing support, so clicking the time bar no longer jumps the display while audio keeps playing from the real position.
- Live spectrum visualizer now moves: the app lacked `NSAudioCaptureUsageDescription`, so macOS silently fed the audio tap zeroed samples. With the usage description in place, the system audio recording prompt appears on first play and the tap delivers real audio after it is allowed.

## [0.2.1] - 2026-12-13

### Fixed

- Spotify picker no longer blocks the app or repeats every launch: it shows once via a modal panel that keeps the run loop alive, respects a one-time dismissal, and only accepts a bundle whose identifier really is Spotify.
- Source failures are visible in Settings and the popover (automation denied, Now Playing helper down, MPD unreachable) instead of failing silently.
- Hung connections no longer wedge a source: AppleScript polls, the Now Playing helper test and MPD requests all carry timeouts and back off.
- MPD polling no longer steals the session every two seconds with a fresh timestamp, and the incumbent source keeps control at equal rank.
- Audio tap creation cleans up after partial failures instead of leaking HAL objects, cover art cache is bounded, and extreme seek or duration values can no longer crash the app.

## [0.2.0] - 2026-12-13

### Added

- Spotify is located natively — persisted picker choice, then LaunchServices by bundle identifier, then known install paths — with the native Finder picker only as a last resort, instead of the name lookup that makes macOS ask where the app is.
- System Now Playing source: every app that publishes to the macOS Now Playing session works, including Plexamp, IINA, VLC, QuickTime and browsers. It runs through a bundled BSD 3-Clause helper (ungive/mediaremote-adapter, vendored under `Vendor/mediaremote-adapter`) executed by `/usr/bin/perl`, delivers inline cover art, and supports transport commands and seeking.

### Fixed

- DMG creation falls back to `diskutil image create` when create-dmg fails (its `hdiutil create` call is broken on current xcode-27 GitHub runners).

## [0.1.0] - 2026-12-13

### Added

- Menu bar item with freely combinable elements: cover art, track title (four layouts, optional scrolling marquee), transport controls and a live audio visualizer; with everything off it shows a waveform symbol.
- Playback coordinator with session priority: a playing source wins over a paused one, the newest update wins a tie, and transport commands reach only the active source.
- Sources: Spotify and Apple Music via AppleScript, and any MPD server over TCP.
- Popover with artwork, spectrum visualizer, seek bar and transport controls.
- Live spectrum from a CoreAudio process tap of the system output mix, with an animated waveform fallback when the tap is unavailable.
- Optional auto-hide of the menu bar item when no track is loaded.
- MediaRemote is deliberately not a source: Apple gated read access in macOS 15.4 and the daemon no longer answers third-party requests (verified on macOS 27.2.1). The coordinator stays source-agnostic so a working route can be added later.
