# First use: design

**Status:** direction approved 2026-12-23. Step 1 is built (PR #24; plan `docs/superpowers/plans/2026-12-23-first-use-fixes.md`).
Step 2's mockup was approved the same day and is built (plan `docs/superpowers/plans/2026-12-23-help-window.md`).

## Why

AmpX should be usable by someone who has never seen it. That person has music files and may not be a DJ or know
Winamp. Success: they get music playing without instructions, find every window, and can look up any control.

## Goals and limits

- Small layout changes only. The Winamp look, the docking and the names `ADD`, `REM`, `SEL`, `MISC` and `LIST OPTS` stay.
- No forced welcome tour, and nothing that must be dismissed.
- Nothing changes for someone who already has a playlist, except the new key, the shorter sliders and the new names.
- DJ features (Automix, Decks, rehearsals) stay in the same places. Help gives them their own chapter.

## Approaches

1. **Fix the windows, then a native Help window (chosen).** Help draws AmpX's real controls, so its pictures can't go
   out of date. More work than a web page.
2. **Help as a web page inside the app.** Quicker to write, but its pictures are screenshots that go stale, as the README's did.
3. **A guided tour on first launch.** People close tours, and it can't be looked up later.

## Step 1: fixes

Pictures: `first-use/windows.png` and `first-use/library-footer.png`.

**Getting music in**
- An empty Playlist shows `DROP MUSIC HERE`, `Files, folders or playlists`, and the keys `ADD FILES…` and `ADD FOLDER…`.
  They go as soon as a track is added. In a Playlist too short for both, only the keys show.
- Files, folders and playlists can be dropped anywhere on the Player and Playlist windows, collapsed or not.
- Play when nothing is playing or paused: with an empty Playlist it opens Add Files; with tracks but none current it plays
  the first one, or a random one with Shuffle on. Today neither happens. Applies to the Play keys, `Space`, `X` and the menus,
  not to the Mac's media keys.

**Finding the windows**
- The Player gets a `LIB` key beside `EQ` and `PL`. To make room, volume goes from 86 to 64 pt and balance from 68 to 44 pt.
- `automix` on the Player becomes a small raised key; its light and blinking stay.
- The mini visualizer gets a tooltip: `Click: next style. Double-click: large visualizer. Right-click: options.`
- The Player's menu key also lists every window and Keyboard Shortcuts.

**Names**

| Now | New |
|---|---|
| File ▸ Add Folder… | Add Folder to Playlist… |
| File ▸ Add Library Folder… | Add Folder to Library… |
| `ROOTS` | `FOLDERS` |
| `ENQUEUE`, `+ QUEUE` | `ADD TO PLAYLIST` |

Menus inside the Playlist and the Library keep the short `Add Folder…`.

**Automix without rekordbox**
- With no rekordbox export in any library folder, and Automix off or nothing playing, the Automix window's display shows the
  three setup steps and an `ADD FOLDER…` key that opens the library's folder panel. It says that tracks still get a
  6-second crossfade without it. Once Automix is mixing, the display works as today.
- It stays hidden while the library is opening, so it never flashes for someone who has an export.

**Written guide**
- `USAGE.md` and `README.md` describe separate docking windows, not one stacked window, and use the new names. The README
  picture is replaced with the current look.

## Step 2: Help (`⌘?`)

One AmpX-style window with chapters down the side. Approved look: `first-use/help.png`; clickable, with every text:
`first-use/help-mockup.html` (open it in a browser from the repository, so it finds the fonts).

- **Start here:** three steps from no music to playing.
- **Explore:** each window drawn with its real controls and sample content. Clicking a part says what it does and its key.
  Parts that explain themselves (Stop, Volume, Search…) are left out (user's decision, 2026-12-23).
  **Show Me** opens the real window and outlines that control.
- **How Automix works:** an animated blend; 8/16/32 bars and Bass Swap/Crossfade change it live. Stands still with Reduce Motion.
- **Keyboard:** a drawn keyboard; pressing or clicking a key lights it and shows its action in each window. Replaces the
  Keyboard Shortcuts window.
- **Problems:** short answers, including each orange Automix message.
- **For DJs:** the library with rekordbox, Automix, rehearsals and Decks.

VoiceOver can read everything, and nothing in Help changes playback or settings.

**The window**
- 1000 × 652 pt, so the Library stays readable. Not resizable, doesn't dock, and remembers where it was. `⌘W`, `Esc` or its key close it.
- It never opens by itself. It opens at Start here, or at the last chapter while it is still open. Help ▸ Keyboard Shortcuts
  opens the Keyboard chapter.
- Decks is not in Explore: it has a card in For DJs and its own keyboard view.
- "Bars" is used without an explanation (user's decision, 2026-12-23).

**Keys while Help is in front**
- Plain keys never reach the player: `Space` or `B` would change playback, `L` would open a file panel.
- In the Keyboard chapter `⌘`, `⇧` and `⌥` combinations also only light up, except `⌘W`, `⌘M`, `⌘Q`, `⌘H` and `⌘?`.

**Show Me** opens, expands or unminimizes the real window, brings it to the front and outlines the part for 4 seconds. If the part
isn't visible there, it outlines the whole window. It presses nothing.

## Left to the builder

Help keeps its own texts, written for newcomers; tooltips and `USAGE.md` stay as they are. Tests keep Help's keys, parts and
orange messages in step with the app.
