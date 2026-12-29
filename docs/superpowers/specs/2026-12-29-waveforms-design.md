# Waveforms and the visualizer's drops

**Date:** 2026-12-29 · **Status:** Approved 2026-12-29 · **Branch:** `feature/waveforms`
**Uses:** [What rekordbox's analysis holds](./2026-12-28-rekordbox-analysis-data.md)
**Changes:** [Automix window](./2026-12-22-automix-window-design.md) § Waveforms. Where they differ, this one applies.

**Changed by:** [Automix navigation](./2026-12-29-automix-navigation-design.md): the Player has its position bar back; colors and clicks are in the Automix window.

**(user)** marks what the user decided, **(my call)** what I filled in.

## Intent

Judging new music should be faster: see a track's shape, jump to the drop, rate it. In the Automix window you should see why a mix moved. The large visualizer should hit the real drops instead of guessing them.

Measured on the user's library (2,391 tracks whose file is there):

| What | Tracks |
|---|---|
| With rekordbox's sections | 2,189 |
| Of those, with at least one drop | 2,172, most with two to four |
| With vocals marked | 1,634 |
| Longer than 15 minutes | 36, the longest 6.6 hours |

## Goals

1. The Player shows the playing track's whole waveform in place of the position bar, with its drops and vocals **(user)**.
2. Its colors are shades of green, and can be switched to one color per band **(user)**.
3. The Automix window shows the same three bands, drops and vocals.
4. The large visualizer uses rekordbox's drops and sections.

## Non-goals

Waveforms in the Library or Playlist; zooming in the Player; hot cues and loops; editing or adding marks; changes to the mini visualizer, to Lights, or to how mixes are planned; new effects in the visualizer.

## Anti-goals

- Seeking gets worse: a click lands somewhere else, or keyboard and VoiceOver control is lost.
- Marks that are guessed. Without rekordbox's data there are none.
- Playback stutters, or the Mac works harder while nothing changes on screen.

## Approaches

| | How | Trade-off |
|---|---|---|
| **A. Measure the file, as the Automix window does today** | Add mids and highs to the bass and whole-track measurement AmpX already makes | Works for every track, also new ones. The wave appears a second or two after the track loads |
| B. rekordbox's own waveforms | Read them from its analysis files | At once, but only for analyzed tracks, so A is needed too. More data in the library and a new library version |

**Picked: A (my call).** New music is what this is for, and it is often not analyzed yet. B would add a second way to get the same picture.

## Design

![The Player today and in three versions, and the Automix window today and new](./waveforms/mockup.png)

The Player is version **A**; its menu switches the colors to **B**. The mockup is the reference for the look. It was drawn from rekordbox's waveforms, so AmpX's own will differ in detail. Its clock doesn't match its white line; the real ones do.

### The Player's waveform

- **Place:** exactly where the position bar is. The window and the other controls don't move.
- **Wave:** mirrored around the middle. Bass is the bright core, mids the shade around it, highs the dark edge. What has been played is dimmer. A thin white line is now.
- **Drops:** a small yellow triangle on top, with a thin line down.
- **Vocals:** a white line under the wave, for as long as they last.
- **Seeking:** click or drag anywhere, as with the bar today. A click on a triangle goes exactly to the start of the drop **(my call)**. The keyboard, the scroll wheel and VoiceOver control the position as today.
- **Colors:** right-click offers **Shades of Green** (default) and **Colors**: bass amber, mids green, highs blue. This works like the mini visualizer's menu, also for VoiceOver, and AmpX remembers it **(my call)**.
- **Until the wave is ready,** and for a file that can't be measured, the well is black with the white line. Seeking works. Marks don't wait for the wave.
- **Nothing loaded:** the well is empty.
- **Collapsed,** the Player has no position bar today and gets no waveform.

### The Automix window

- The playing track in three shades of green, the next one in three shades of blue. The Player's color choice doesn't apply: here green and blue tell the tracks apart.
- Drops and vocals as in the Player, on both tracks. The triangles can't be clicked.
- The bass still disappears where the bass swap cuts it, and a mix still fades both tracks as today.

### Drops

A drop is the start of a chorus section that follows another kind of section. Several chorus sections in a row are one drop, and one at the very start of a track isn't marked **(my call)**. This needs a beat grid and sections; Lights already treats chorus sections as drops, and keeps its own alternation between drop A and B.

In songs with a verse and chorus, the triangle marks the chorus.

### The large visualizer

- With sections, it gets AmpX's drops, as defined above, and the sections: up and chorus count as high energy, every other kind as low **(my call)**. It already builds up over the last 6 seconds before a drop and fires on it.
- A track with sections but no drop gets none; it isn't guessed.
- Without sections, it analyzes the file as today.
- The page inside the visualizer isn't changed.

### Data

- **Vocals, sections and beat grid** are already in the library. One lookup by file gives the marks to the Player, the Automix window and the visualizer, so all three agree.
- **New analysis** from rekordbox shows up while the track plays.
- **No new library version,** and nothing is written to rekordbox or to the files.
- **Each file is measured once,** also when the Player and the Automix window both show it. Only the tracks on screen are kept in memory.

### Speed

- Nothing is measured while neither window shows a waveform, and measuring never delays playback.
- An 8-minute track takes under 2 s, as today, with the two new bands.
- While playing, the Player redraws only when the white line moves by a pixel; paused, it doesn't redraw.

## Edge cases

| Case | Result |
|---|---|
| Sets of several hours | Same behavior. The wave takes longer to appear, and moving to another track stops the measuring |
| Track not in the library | Wave without marks |
| Marks past the end of the file | Left out |
| Two drops closer than a triangle's width | Both drawn; a click takes the nearest |
| Automix switches tracks during a mix | The waveform changes to the new track together with the title and clock |
| Track changes while its wave is being measured | The old wave never appears under the new track |
| Library closed or rekordbox sync off | Marks from what the library already has, or none |

## Docs

`USAGE.md` and the Help window explain the waveform, the marks and the color menu. `docs/BRAND.md` gets a line for the waveform colors and the drop marks, because yellow is reserved there today.

## Checks

- **Tests:** a low, a middle and a high tone land in the right band; the drop rule on made-up sections; a click on a triangle, next to it, and at both ends; keyboard, scroll wheel and VoiceOver; the color choice survives a restart; no measuring while hidden; one measuring for two windows; a late result for an old track is dropped; the visualizer's data with sections, without a drop and without sections; new analysis while playing.
- **On a copy of the library:** drops per track match the table above.
- **By eye:** both windows against the mockup, in both color sets.
- **By ear, by the user:** three tracks, clicking each triangle. The drop should start right there. The visualizer should fire on it.

## Left to the builder

Type names, how the drawing is split, exact shades, where the two bands are divided (around 150 Hz and 2.5 kHz), and how the marks reach each window.
