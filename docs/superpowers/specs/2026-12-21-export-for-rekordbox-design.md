# Export Playlist for rekordbox (short design)

**Date:** 2026-12-21 · **Status:** Approved by the user (2026-12-21) · **Branch:** `feature/practice-decks`

## Intent

The order the user settles in AmpX has to reach the USB they play from, through rekordbox. AmpX never writes rekordbox's database (DJ mode non-goal), so it exports a playlist file that rekordbox imports.

## What exists

**File ▸ Save Playlist** already writes an `.m3u` (`PlaylistManager.saveM3UPlaylist`): `#EXTM3U`, then one path per line, **relative** when the track sits under the playlist's folder. It writes no `#EXTINF` lines.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **New "Export for rekordbox…" writing M3U8 with absolute paths** | Small; rekordbox matches absolute paths to tracks it already analysed, so grids and cues carry over | **Chosen** |
| Change Save Playlist itself | One command, but relative paths are a feature for portable playlists | Rejected |
| rekordbox XML with a `PLAYLISTS` node | Richer, but rekordbox's XML import is a separate, more fiddly pane | Rejected |

## Design

- **Playlist ▸ Export for rekordbox…** (and in the Playlist module's menu). A save panel with `.m3u8`, named after the Playlist if it has a name, else `AmpX set YYYY-MM-DD.m3u8`.
- Content: UTF-8, `#EXTM3U`, then per track `#EXTINF:<seconds>,<Artist> - <Title>` and the **absolute** path, NFC-normalised (rekordbox's collection paths match on NFC; see the rekordbox sync notes).
- Tracks without a file URL are skipped, as Save Playlist does.
- In rekordbox, the user imports it with **File ▸ Import ▸ Import Playlist** (to be confirmed on first use; if rekordbox rejects `.m3u8`, fall back to the `.m3u` extension with the same content).

## Left to the builder

Menu wiring and a unit test of the content (EXTINF line, absolute and NFC paths, skipped URL-less tracks).
