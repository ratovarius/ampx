# Between the Playlist and the Library

**Date:** 2026-12-30 · **Status:** Approved 2026-12-30 · **Branch:** `feature/library-playlist-navigation`
**Changes:** [Better mixes](./2026-12-28-better-mixes-design.md) § Suggestions by sound, which now leaves some tracks out. Its order stays.

## Intent

The user builds sets with both windows open. Going from a Playlist track to the Library, and from MIXES WELL to a place in the Playlist, should not need a new search.

## Design

**Show in Library** (user), in the Playlist's right-click menu below Show in Finder:

- Opens, expands or brings forward the Library window, selects the clicked track, scrolls to it and gives the list the keyboard.
- When a search or filter hides the track, all filters are cleared. The sort stays.
- Dimmed when the track is not in the Library. A library track whose file is missing can still be shown.
- A report or tag summary covering the list closes; for the summary that means Cancel.

**Drag from MIXES WELL** (user): a match can be dragged to the Playlist and lands where it is dropped, as from the Library's list. Double-click still adds it to the end.

**The Playlist scrolls during a drag** (user):

- Holding the pointer within 24 pt of the top or bottom edge of the rows scrolls that way, from 60 pt/s at the inner limit to 600 pt/s at the edge. In a short list the zone is at most a quarter of its height.
- It also works while the pointer stands still. It stops at the end of the list, on leaving the zone and on release.
- It works for anything dropped into the Playlist and for moving tracks inside it. While moving tracks, a pointer beyond the edge counts as at the edge.
- During a drag the Playlist does not jump to the playing track.

**MIXES WELL leaves out** (user):

- Tracks already in the Playlist. An added track disappears at once and returns when it is removed.
- Other versions of the reference's song. When Automix picks the next track, it leaves these out too.

**Same song** (my call): the same title without anything in brackets, a leading artist (`Artist - Title`) or a trailing version (`Title - Extended Mix`), ignoring case, accents and punctuation; and at least one artist word in common, from the artist or the leading part of the title. Without any artist on either side, the title is enough. With an artist on one side only, they are different songs.

## Measured

On the user's collection (2,357 tracks, outside the app, 2026-12-30): another version of the same song was among the first ten suggestions for 197 of 2,212 tracks (9%), and the very first for 142. The same-song rule gave 237 pairs in the whole collection; the 35 looked at were all right.

Comparing the end of one track with the start of the next, instead of whole tracks, predicted the next track worse in all three Practice Sets (29 transitions). So the order stays.

## Approaches

| Question | Options | Outcome |
|---|---|---|
| Dropping from MIXES WELL | **The file drag the Library's list already uses**; an own drag type | File drag: the Playlist already takes it at a position |
| Track hidden by a filter | **Clear the filters**; show it on its own | Clear: the track appears among its neighbours |
| Tracks already in the Playlist | **Leave out**; mark | Leave out (user) |

## Non-goals

A new ranking; dragging several matches at once; Show in Library in other windows; hiding versions of songs that are in the Playlist but are not the reference; a new setting.

## Testing

Unit tests for each rule above. In the real app: Show in Library with the window closed and with a filter on; a drag from MIXES WELL to a row that starts out of view; moving a track the same way.
