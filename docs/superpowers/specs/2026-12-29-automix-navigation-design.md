# Position bar back in the Player, navigation in the Automix window

**Date:** 2026-12-29 · **Status:** Approved 2026-12-29 · **Branch:** `feature/automix-navigation`
**Changes:** [Waveforms](./2026-12-29-waveforms-design.md) § The Player's waveform, and the [Automix window](./2026-12-22-automix-window-design.md), whose non-goals ruled out scrubbing. Where they differ, this one applies.

## Intent

After using it, the user wants the Player's original position bar back, and the waveform with its colors and clicks in the Automix window, where the mix is.

## Design

- **Player:** the original position bar, in look and behavior. No waveform, drops or vocals there.
- **Automix window:** three bands, drops and vocals on both tracks, as before.
- **Colors:** right-click the waveforms for **Shades of Green and Blue** (default) or **Colors**: bass amber, mids green, highs blue, on both tracks. AmpX remembers it; VoiceOver offers it too.

| Click | Result |
|---|---|
| The playing track, before the mix | Jumps to that moment |
| A triangle there | Jumps exactly to the drop |
| The mix, or the next track | Jumps to 15 seconds before the mix |
| Anywhere during a mix, below the playing track before the mix, or past the track's end | Nothing |

- The last 2 seconds before a mix count as the mix: Automix needs that long to load the next track (`MixPoints.nowLead`).
- A triangle inside the mix goes to 15 seconds before it, like the rest of the mix.

## Approaches

| | Trade-off |
|---|---|
| **A click in the mix goes to 15 seconds before it** (picked) | You hear the whole transition, but not the exact spot you clicked |
| A click in the mix goes to that spot | Exact, but too late for the planned blend, so usually a plain crossfade |

## Non-goals

Dragging, clicks on the next track's own time, showing more than up to the next mix, changes to how mixes are planned.
