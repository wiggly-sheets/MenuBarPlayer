# Sources

MenuBarPlayer has 15 source IDs. Only Now Playing, Spotify, and Apple Music are on by default; everything else is opt-in under Settings > Sources. A source that cannot honestly provide a feature disables that control instead of faking it.

Capability key: **Yes** = implemented and works where the player/server supports it. **Read** = state is shown but writes are ignored by the player. **Display** = queue is listed but rows cannot be clicked to jump. **No** = no honest API surface.

| Source | Transport/seek/stop | Shuffle | Repeat (one) | Queue | Jump | Cover art | Waveform precompute |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Now Playing (MediaRemote) | Yes / Yes if scrubbing advertised / Yes if stop advertised, else pause fallback | Yes if reported | Yes if reported | Yes if player publishes a queue | Only if player advertises command 131 (Apple Music) | Yes (synthetic artwork scheme) | Via borrowed `localPath` from a same-track candidate |
| Spotify (AppleScript) | Yes / Yes / Stop falls back to pause | Yes | Yes (track) | No | No | Yes (artwork URL) | Session-recorded only |
| Apple Music (AppleScript) | Yes / Yes / Yes | Yes | Yes (one/all) | No (use Now Playing for its queue) | Via Now Playing when it wins | Borrowed from MediaRemote same-track | Yes (Music location path) |
| MPD | Yes / Yes / Yes | Yes | Yes (single after repeat) | Yes | Yes | Yes (albumart protocol) | Yes for files on this Mac |
| mpv | Yes / Yes / Yes | Yes (property) | Yes (loop-file) | Yes | Yes | Embedded art from local file | Yes (metadata path) |
| IINA | Yes / Yes / Yes | Yes (property) | Yes (loop-file) | Yes | Yes | Embedded art from local file | Yes (metadata path) |
| VLC | Yes / Yes / Yes | Yes (toggle, guarded) | Yes (repeat flag) | Yes | Yes (`in_play`) | Yes (meta `arturl`) | Yes (file URI leaf) |
| Jellyfin | Yes / Yes / Yes | Yes | Yes | Yes | Display only | Yes (primary image + token) | Session-recorded only |
| Emby | Yes / Yes / Yes | Yes | Yes | Yes | Display only | Yes (primary image + token) | Session-recorded only |
| Plexamp | Yes / Yes / Yes | Read only on desktop | Yes | Yes (local PlayQueue file) | Yes (`skipTo`) | Yes with your Plex token (album path preferred over artist art) | Yes (PMS stream URL decode) |
| Swinsian | Yes / Yes / Yes | Yes (track shuffle) | Yes (repeat single) | Yes | Display only | No (picture data only; Now Playing may cover it) | Yes (track path) |
| Kodi | Yes / Yes / pause fallback | Yes | Yes | Yes | Yes (`GoTo` index) | Yes (`art.thumb` decoded) | Yes for local files |
| JRiver | Yes / Yes / Yes | Yes | Yes (never writes Stop) | Yes | Display only | Yes where endpoint responds (binary artwork to temp file) | Yes if Filename is a local path |
| Beefweb (foobar2000/DeaDBeeF) | Yes / Yes / best-effort | Single conflated mode | Single conflated mode | Yes | Yes | No surface | Yes (%path% column for local files) |
| Lyrion | Yes / Yes / Yes | Yes | Yes | Yes | Yes | Yes (LMS cover service) | Session-recorded only |

## Per-source setup and limits

### System Now Playing (MediaRemote)

- Covers every app publishing to the macOS Now Playing session. Settings: toggle only.
- Reads state through the bundled `mediaremote-adapter` helper run via `/usr/bin/perl` (see README Security). Verified live on macOS 27.2.1.
- Shuffle/repeat appear only when the player publishes mode keys or toggle commands; flavour (albums vs tracks shuffle) is remembered and reused on write.
- Queue: the helper requests up to 100 items; rows are usable only when the first item is the current item. Click-to-jump uses private command 131 with both queue offset and content-item ID, and only when the player advertises it (Apple Music). Never step through a queue with next/previous as a jump fallback — that scrobbles and mutates history.
- Seek works only when the player advertises scrubbing; otherwise the seek bar stays inert (full-strength look, no reaction) via `Coordinator.canSeek`.

### Spotify / Apple Music (AppleScript)

- Poll every 2 s; first launch needs macOS Automation permission.
- Spotify location: bundle ID, then known paths `/Applications/Spotify.app`, `~/Applications/Spotify.app`; the Finder picker ("Choose Spotify.app…" in Settings) is the last resort and is remembered.
- No queue surface exists in either app's scripting dictionary. Music's current playlist is **not** its playback queue (wrong under shuffle/radio/explicit Up Next), so we never present it as Up Next. Use the Now Playing source for Apple Music's queue.
- Covers: Spotify provides an artwork URL. Music artwork is raw picture data with no URL/file surface, so the coordinator borrows cover art from a same-track MediaRemote state when one exists.

### MPD

- TCP, host/port in Settings (default `127.0.0.1:6600`), optional password in Keychain (`com.zm.menubarplayer.mpd`).
- Repeat-one uses MPD `single` on top of `repeat`; consume mode is suspended while single is on and restored afterwards (state persisted across restarts).
- Cover art uses MPD's chunked `albumart` protocol. Waveform paths: absolute file paths directly; relative `file` values are resolved against the discovered music directory (mpd.conf `music_directory`, then mounted volumes, then `~/Music`) — only for local hosts, never for remote servers.

### mpv and IINA

- One implementation (`MPVSource`) parameterized by source ID and socket path. Default socket `/tmp/mpv-socket` (mpv) and `/tmp/iina.sock` (IINA).
- mpv: start with `--input-ipc-server=<path>`. IINA: enable the same mpv option in Preferences > Advanced, then set the path in Settings.
- Shuffle is the mpv `shuffle` property (present in mpv 0.42). Repeat-one is `loop-file`; note `loop-file` reads back as the string `inf` when on. Properties can be unavailable right after launch — treated as unknown, not as off.

### VLC

- HTTP web interface (`requests/status.xml`, `requests/playlist.xml`). Settings: host, port (default 8080), password in Keychain (`com.zm.menubarplayer.vlc`), read per request as Basic auth `:<password>`.
- `pl_random`/`pl_loop`/`pl_repeat` are toggles, so writes are guarded by the last observed status. Jump uses `in_play&id=<leaf id>` with the leaf-id-by-index map captured at queue fetch (playlist XML leaf ids are not in display order). Seek is absolute seconds (`seek&val=`).

### Jellyfin and Emby

- Server URL + token in Settings (Keychain services `com.zm.menubarplayer.jellyfin` / `.emby`). Auth header carries Client/Device/DeviceId/stable-UUID + Token (Jellyfin) or `X-Emby-Token` (Emby). DeviceId is generated once and stored in defaults.
- Sessions are re-resolved every poll (session ids change on reconnect). Audio + remote-capable sessions only; prefer the session belonging to the token's user (`/Users/Me`).
- Ticks are 10^7 per second. Jellyfin `PlaybackOrder` is unreliable in some web clients, so shuffle may read unknown there; Emby's `Shuffle` flag is used first, then `PlaybackOrder`.
- Queues are id lists; metadata is joined by ID from `/Items` (duplicates collapse in responses, so join by playlist item id where possible). No native jump on either server — display-only by design. Never call the `/Sessions/Playing*` progress-reporting endpoints from a controller.
- Covers: primary-image URL from item id + stored token (`api_key` query), built in memory at state-build time.

### Plexamp (Companion API)

- Local only: `http://127.0.0.1:32500`, no Companion token, toggle-only settings plus an optional Plex server token for cover art (Keychain `com.zm.menubarplayer.plexamp`).
- Timeline poll requires a strictly increasing `commandID` on every request. Transport/repeat/seek/`skipTo` jump are verified; `createPlayQueue` is destructive and must never be called. Step forward/back and navigation endpoints 404 even when the timeline says controllable.
- Queue details come from `~/Library/Application Support/tv.plex.plexamp/PlayQueue.json`; the timeline is trusted for the current item (the file's selected item can lag). In that file `art` is the **artist** image and `thumb` is the **album** cover — the wire code prefers the path whose metadata id matches the album (`parentRatingKey`).
- Shuffle: the desktop player ignores shuffle writes and greys the control for queues (only playlists can shuffle). We read the timeline attr honestly and send writes harmlessly; do not claim shuffle toggling works on desktop Plexamp.
- Token story: the token Plexamp keeps in its AsyncStorage is rejected (401) by at least one real server setup, so cover art falls back to the user-pasted Plex token from Settings. The AsyncStorage read remains as a fallback. Never print either token.

### Swinsian

- AppleScript (`com.swinsian.Swinsian`); shuffle is `track shuffle`/`none` (album flavour reads true but writes track), repeat is the pair (`repeat single`, `repeat queue`) written together. Both properties are new in Swinsian 3.1.0; reads are try-wrapped.
- Queue is fetched on demand only (`tracks of playback queue`, capped), never in the 2 s poll; index 0 is current. No clean jump verb exists (`play tracks` inserts after current and duplicates) — display-only.

### Kodi

- JSON-RPC POST only (`http://host:8080/jsonrpc`); username defaults to `kodi`, password in Keychain (`com.zm.menubarplayer.kodi`).
- Always re-resolve the active audio player id before control calls (stale ids return envelope error -32100). `Playlist.GetItems` is called with no limits and no sort or positions stop matching reality.
- Jump is `Player.GoTo` with an integer position while playing. Repeat values are sent explicitly (`off`/`one`/`all`), never cycled. No verified stop endpoint — Stop pauses.

### JRiver (MCWS)

- All GETs under `/MCWS/v1/`, zone `-1` (ID) on playback calls. Optional Basic auth (username + Keychain password, `com.zm.menubarplayer.jriver`); localhost needs no access key.
- State/shuffle/repeat come from `Playback/Info`, `Playback/Shuffle`, `Playback/Repeat`. Repeat `Stop` reads as unknown and is never written. `Pause` toggle-vs-set semantics are unverified upstream, so explicit Play/Pause are used.
- Queue is `Playback/Playlist?Action=JSON` (large queues are returned whole). No verified jump endpoint (an MCC candidate exists but is unverified) — display-only. Cover art fetches the binary `Playback/Artwork` endpoint by FileKey to a temp file, best-effort.

### Beefweb (foobar2000 / DeaDBeeF)

- Plugin HTTP API on port 8880, no auth. Settings: host/port only (`foobarEnabled` keys predate the Beefweb rename; the label is "Beefweb (foobar2000/DeaDBeeF)").
- Shuffle and repeat are one conflated `playbackOrder` enum (`Default`, `Shuffle (...)`, `Repeat (playlist)`, `Repeat (track)`), matched **by name** because enum order varies by build. Consequence: setting shuffle clears repeat to unknown and vice versa. This is documented in code and unavoidable without a second mode dimension.
- foobar2000 has no released macOS Beefweb build upstream (0.10 releases are Windows-only) — the app bundles an upstream-master build and Settings > Sources > Beefweb installs it into `~/Library/foobar2000-v2/user-components/` (restart foobar afterwards). Live-verified against foobar2000 2.26.4. DeaDBeeF on macOS ships its own plugin; the same source drives it, but its playbackOrder names may differ, in which case shuffle/repeat read unknown while transport/queue still work.

### Lyrion

- LMS JSON-RPC POST `http://host:9000/jsonrpc.js`, `slim.request` method. Settings: host/port only (default 9000).
- Pick the first player that is playing, else the first player. Queue window `status 0 500` with `tags:adtl`; elapsed comes from `time` (or `_time` when paused). Repeat: 0 off / 1 one / 2 all. Shuffle: 0 off / 1 tracks / 2 albums (read as bool).
- Cover art: `http://host:port/music/<coverid>/cover.jpg` from the status/loop cover id.

## Not integrated (and why)

- **Spotify Web API queue/jump** — possible in theory (queue endpoint + context-replacing play), but needs Premium, per-user OAuth with your own client ID, and current dev-mode policy restricts client/user counts. Not implemented; do not add without the user's own credentials and an explicit go-ahead.
- **Roon** — user-excluded; also a heavyweight partner API.
- **Infuse** — URL-scheme/x-callback send-to-play only; no playback state surface. Now Playing covers basic transport when Infuse publishes there.
- **Navidrome/Subsonic direct** — the server stores client-saved queues but has no live remote-control session; presenting a saved queue as Up Next would fake state. Use `foo_navidrome` inside foobar2000 + Beefweb instead.
- **AirPlay receiving / other-device control** — no public API for receiving AirPlay in-app, and no public cross-device transport API. The only honest other-device path would be a DLNA/UPnP AVTransport controller; not implemented.
- **DeaDBeeF-native source** — unnecessary; Beefweb covers it (above).