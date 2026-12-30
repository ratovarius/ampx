# Lights: follow rekordbox

**Date:** 2026-12-29
**Status:** Built on 2026-12-30. Not tried yet: the final build with an XDJ-RX (see "Checks still open"). Approved by the user on 2026-12-29, with the mockup. Items marked *(my call)* were in the approved draft but not discussed.
**Builds on:** [Lights over MIDI](./2026-12-24-lights-midi-design.md), [Richer looks](./2026-12-28-lights-looks-design.md), [Automix window](./2026-12-22-automix-window-design.md)

## Intent

The user plays sets from rekordbox 6.8.8 with an XDJ-RX and wants the light show AmpX gives for its own playback. rekordbox shares only tempo and beat (Ableton Link), so nothing tells Lightkey about builds, drops or a pause.

The user's scope, 2026-12-29: start simple. The lights should be great while a track is playing. They don't have to be perfect during a mix. The same day they asked for a window in the style of Automix that shows the input is rekordbox, the track, its BPM and so on, and asked why a track had to be in AmpX's library. It doesn't.

**Success:** play a track in rekordbox, and within about 5 seconds the lights are on its beat and change look with its sections until it ends. Pause freezes them.

## Goals

- **Playback ▸ Follow rekordbox**, off by default and remembered *(my call)*. The lights use it while Lights is on.
- A **Rekordbox** window that shows what AmpX hears, where it is and what the lights do.
- Any track that rekordbox has analysed and that is a file on this Mac, whether or not it is in AmpX's library.
- The same looks, notes and timing as today. Nothing changes in Lightkey or in the MIDI contract.
- The pitch fader works: AmpX follows the speed it hears. Tested from −3 to +4%; made to search ±8%.
- rekordbox is not modified.

## Non-goals (v1)

- Good lights during a mix, a loop, scratching or a hard pitch sweep. Holding steady is enough.
- Reading the XDJ-RX's buttons and faders.
- Streaming tracks: rekordbox has no file open for AmpX to compare with.
- Tracks rekordbox hasn't analysed: nobody knows where their beats and sections are.
- Controlling rekordbox from the window.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **Listen to rekordbox and match the sound against the files it has open** | Works with v6 and any controller. Needs a few seconds to find its place | **Chosen** |
| Read rekordbox's memory (rkbx_link) | Exact, but its Mac version doesn't support 6.8.8 or 7.3.0 and rekordbox must be re-signed | Rejected |
| React to the sound only | Simplest, but can't know a drop is coming | Rejected |
| Also use the XDJ-RX's MIDI | Faster in a mix, but ties it to one controller | Later, if mixes need it |

## Behaviour

| Moment | Lights |
|---|---|
| A track starts, nothing followed yet | Home, note 61, until AmpX finds the place |
| Found | Clock and look from the next bar line, as when AmpX plays |
| Pause | Stop; the look freezes, strobes go off. As today |
| Resume | Searches again, first at the place where it paused |
| Mix, or the match gets weak | The beat goes on at the last speed and the look holds. No strobes |
| The other track is clearly found and the first is not | Switches to it at its next bar line |
| Nothing found for 20 s *(my call)* | Home, no clock |
| AmpX itself plays | AmpX's own track wins *(my call)* |
| rekordbox quits | Everything is released, as after a stop |

A place that is wrong by whole bars is acceptable: repeating music causes it, the beat stays right and the look is nearly always the same.

## The window

![Six states: following, searching, holding in a mix, paused, no track data, rekordbox closed](./lights-follow-rekordbox/mockup.png)

The mockup uses the real waveform and sections of one of the user's tracks. Its keys (10A, 9A), speeds and positions are examples. Approved with the mockup on 2026-12-29.

- A module like Automix: 490 × 255 pt, fixed size, with docking, collapse, close and saved position. Title **REKORDBOX**. **View ▸ Rekordbox** shows and hides it, and it starts closed. Turning Follow on doesn't open it, and closing it doesn't stop the lights.
- **Keys:** FOLLOW and LIGHTS, the same settings as in the menu.
- **Input**, top right: rekordbox and its version, or NO INPUT.
- **NOW:** artist and title, the BPM as heard, and the Camelot key, in green. The whole track's waveform with a white line at the current place.
- **Section strip** under the waveform: drop bright green, build mid green, groove dark green, break blue.
- **ALSO:** the other loaded track, in blue. With more than two, the one loaded last.
- **Countdown** to the next change of look, such as DROP IN.
- **Middle:** the section and its bar, one cell per bar, and the pitch.
- **Lamps:** ON THE BEAT, SEARCHING, HOLDING, PAUSED, NO DATA or NO INPUT, and the look the lights show.
- With Lights off, the window still follows and the look lamp is off.
- Collapsed: the FOLLOW key, the countdown and the bar cells, like Automix.

When something is missing the window says what: rekordbox isn't open, recording isn't allowed, AmpX has no access to rekordbox's folder, or the track is streamed or not analysed.

## How it works

1. **Which tracks:** a small XPC service inside AmpX lists the audio files rekordbox has open, and opens them for AmpX to read, because the sandbox may not have access to their folder. The sandbox blocks the list in the app itself. The service has no sandbox and does only this.
2. **What they are:** title, artist, key, genre, beat grid and sections come from rekordbox's database and analysis files, by the file's path. AmpX already reads all of these except the genre. This needs the rekordbox folder access and the database key AmpX uses today.
3. **What it hears:** a Core Audio process tap on rekordbox's first two output channels, its master. The headphone cue is on channels 3 and 4 and must stay out. Sound is analysed in memory and never saved.
4. **Where:** every 250 ms the last 1.5 to 8 s are compared with each open file: log energy in 32 bands at 100 frames a second, minus its 1 s average, so loudness doesn't matter. A full search finds the place and speed; after that a small search round the expected place follows it.
5. **Lights:** the place and speed become a `LightsMoment`. `LightsTimeline`, `LightsPump` and Lightkey stay as they are, apart from holding a look without strobes.

`LightsController` today takes its state from the player and Automix. It gets a second source, the same published state that the window shows, so the two can't disagree. The window reuses Automix's keys, lamps, digits and waveform drawing. The matcher is a pure type without audio or MIDI, so it can be tested alone.

macOS asks once for permission to record system audio. This needs a usage text in `Info.plist` and the audio input entitlement. Update `docs/TECH_STACK.md` with the tap and the service.

## What was tested (2026-12-29)

A throwaway Python version, with rekordbox 6.8.8 and the XDJ-RX over USB.

| Test | Result |
|---|---|
| Two recordings of the user's playing, sound only | Right in 2 to 4 s, or 2 s after a resume. Never wrong while one track played at a steady speed. Not found during hard pitch sweeps in a quiet intro |
| 8 whole tracks in 6 genres, up to 7 minutes each, −3 to +4% with key lock, computer-made | Found in 2.5 to 4 s. The right look 99 to 100% of the time once found. 6 were always in the right place; 2 techno tracks were a few bars off for 8 and 10% of the time |
| Speed | About 20 to 60 ms of work per update, 330 ms at worst, in Python |
| Sandboxed app | The tap can be created. The list of open files is refused in the app and works from the service. The app can't open a listed file directly, but can through a bookmark that the service makes |

**Not tested then:** a whole track played from rekordbox, sound captured by the sandboxed app, and the delay between the sound and the lights.

The scripts and recordings are in `~/ampx-spikes/lights-follow-rekordbox`. The recordings are copyrighted music: don't commit them.

## What was measured in AmpX (2026-12-29)

One psytrance track played from rekordbox, with the real lights. The times come from logs of AmpX's MIDI and Lightkey's DMX, and from one filmed run with claps.

| Measured | Result |
|---|---|
| AmpX's beat against the kick, as seen and heard | 36 to 50 ms early. No offset added |
| Flashes and colours against the kick | Drop B 13 ms early (80% between 27 early and 2 late), Drop A 5 ms early (80% between 18 early and 55 late, the late ones while rekordbox dropped blocks of sound) |
| Drop A's 35° swing, sent on the kick over 0.3 s | Halfway after 0.4 s, done after 0.6 to 0.7 s: a beat and a half late |
| Drop B's 15° swing, sent on the kick | Done after 0.4 s, just before the next kick |
| Pause | Lightkey still after 0.1 s, the heads after 0.4 s. MH2's dots went on turning |
| Finding the place after a pause | 1.7 to 4.5 s, now 1.7 to 2.2 s. Two faults: up to 0.2 s of silence was compared with the sound, and a resume too short to find left the remembered place behind |

Two filmed runs with claps: the phone's sound is 87 to 90 ms after its picture, the same at both ends of a film. Tools: `~/ampx-spikes/lights-follow-rekordbox/tools`.

A third film, with those changes:

| Measured | Result |
|---|---|
| Flashes and colours against the kick | 2 to 21 ms early in the drops |
| Drop A's swings | Done 50 to 80 ms before the kick |
| The same after a pause | Half a beat late: Lightkey's steps go on from where Stop froze them. AmpX now restarts a drop's note on the first beat after Start. Checked in Lightkey's output: after a pause the swings start at beats 0.6, 2.6, 4.6 and 6.5 |
| Pause | Dots and pattern told to stop after 0.06 s, the heads still after 0.7 s when a swing had just begun. The dots stay in place |
| Lightkey under load (load average above 100 just after the film) | Its output froze for up to 0.6 s three times, in the middle of a swing. AmpX's clock was never more than 13 ms late |

The last run, on the build with all of that, with a mix into a second track 3.6 to 4.4% faster:

| Measured | Result |
|---|---|
| First find | 1.6 s |
| Drop A's swings | All 31 in its two full stretches start 1½ beats before their kick |
| The mix | The lights moved to the second track by themselves, with a gap of 1.5 s in the beat |
| Lights after AmpX starts | On 1 s after AmpX's MIDI source. Before, Lightkey missed the first look |
| CPU | The matcher takes 4% of a core in an optimised build |

The user was happy with the lights on 2026-12-29. **Not seen in the logs:** unplugging the XDJ-RX, quitting rekordbox, and whether key lock was off. **Not solved:** rekordbox drops blocks of 4 to 5 ms of sound, about 10 a minute, since before AmpX listened. The user set this aside.

**Changed with the user:** Drop A's swings start 1½ beats early, to arrive on the kick. In a pause AmpX holds the new notes 73 and 74, which stop MH2's dots and MH1's shake. Both need the project `Lightkey Looks early swings.lightkeyproj`.

**Lightkey's beat source must be AmpX** (beat indicator > External > AmpX). In the first filmed run it wasn't: Lightkey ran at its own 135 BPM under a 143 BPM track, also in the pause, and the lights looked late and slow. Check this first when the lights seem out of time.

### The final build, without a controller (2026-12-30)

The real tap on a very quiet test song (about −46 dB), played to a virtual sound device by AmpX's test program:

| What happened | What AmpX did |
|---|---|
| The song starts | Follows it 1.5 s after the first sound arrived; the tap itself took 2.7 s to start |
| The device disappears | Paused after 1.1 s |
| The device comes back and plays | Follows again after 2.6 s, at the right place |
| Pause, then on | Paused after 0.4 s, follows again after 1.7 s |

- A tap sends buffers all the time, also from a silent rekordbox. 2 s without any means it is dead, and AmpX makes a new one.
- The tap doesn't use Core Audio's auto-start key: with it, starting can wait for ever for the first sound.
- A process without a run loop, like the service, finds a program again after it quit and restarted.

### Checks still open

With the XDJ-RX: unplug it for 10 s while a track plays; Master Tempo off at +4%; quit and reopen rekordbox while a track plays. No crackle in ten minutes with the window open.

## Checks

- **Tests**, with generated sound: finds the place at several speeds and volumes; follows a slow pitch change; holds through a second track; switches when the first is gone; never moves on a weak match; silence means pause; a resume continues.
- **Lights tests:** a hold keeps the clock and look and releases 69 and 70.
- **Window tests:** the text, countdown, cells and lamps for each state in the mockup; a track outside AmpX's library works.
- **Replay** both recordings through the Swift matcher: no worse than the table above.
- **With the user:** play three whole tracks from rekordbox, at least one techno and one psytrance. Drops and builds land on the beat by eye. If the lights are always early or late, add one fixed offset.
- rekordbox's sound must not crackle while AmpX listens.

## Size

Medium, in two steps *(my call)*: first the service, the tap, the matcher and the lights, checked with the user; then the window. Branch `feature/lights-follow-rekordbox` from `develop`.
