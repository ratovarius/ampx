# Rehearse Transitions (short design)

**Date:** 2026-12-21 · **Status:** Approved by the user (2026-12-21) · **Branch:** `feature/practice-decks`, on top of Automix (PR #17)

## Intent

Before a gig in about two weeks, the user wants to know both playlists, their order and every transition. Listening to every track in full takes hours. Rehearse Transitions plays only the transitions, so a 20-track set is heard in about 15 minutes, and the weak pairs get marked for practice on the Practice Decks.

## Goals / non-goals

- **Goal:** for each consecutive pair in the Playlist, play the last 30 s before A's mix-out, the Automix blend, and 15 s of B, then jump to the next pair's lead-in.
- **Goal:** show where each transition happens and why it should work, then let the user mark it.
- **Non-goal:** changing how Automix plans or plays a blend. Rehearse only seeks around it.
- **Anti-goal:** a rehearsal that sounds different from Automix. The blend is Automix's own.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **Seek around Automix's blends** | Reuses all of Automix; only adds seeks and an overlay | **Chosen** |
| Pre-render each transition to a file | Exact clips, but every Playlist edit re-renders, and it's a second mixing engine | Rejected |
| Play the pairs on the Practice Decks | No beatmatching rules to reuse there; the decks are for doing, not listening | Rejected |

## Design

- **Automix ▸ Rehearse Transitions** (toggle; off with fewer than two tracks). Turning it on turns Automix on for the session and starts at the pair (current track → next), or at the first pair when none is left from there. Turning it off leaves Automix and playback as they are.
- **Lead-in:** the live track seeks to `mixOut − 30 s` (or its start if shorter). The track plays at its own tempo from there, because in a full set Automix has eased it back by then. Automix's planned transition then runs unchanged.
- **After the blend:** 15 s after the blend ends, the new live track seeks to its own next `mixOut − 30 s`. The last track in the Playlist plays 15 s and stops.
- **Plain crossfades** (no grid, sets, out of tempo range) are rehearsed the same way around their 6 s crossfade.
- **Overlay** in the Player module's title strip while rehearsing: `3/19  A → B  out bar 113 · 8A → 9A (+1) · 124.0 → 125.5 (+1.2%) · Bass Swap 16 bars`. The mix-out bar is counted from A's first downbeat, as Automix does, so the user can find it on the Practice Decks' beat lines.
- **Marks:** `G` marks the pair good, `R` marks it "practise". The mark is shown on B's Playlist row (a small `✓` or `•`) and saved with the Playlist state. Both are also in the Automix menu, active during a rehearsal. **Automix ▸ Only Pairs Marked to Practise** rehearses only the pairs marked `•`; it is available once there is one.
- **Next / Previous** during a rehearsal jump to the next / previous pair's lead-in.

## Left to the builder

Overlay drawing, where the mark is stored in Playlist persistence, and tests: lead-in seek times, last-track stop, mark persistence, marked-only skipping.
