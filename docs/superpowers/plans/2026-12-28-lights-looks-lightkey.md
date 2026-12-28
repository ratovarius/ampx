# Lights: richer looks, part 1 (Lightkey) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build and tune the new looks in a copy of the user's Lightkey project, playable by hand and ready for AmpX's notes 68 to 71.

**Architecture:** First measure what the lights and Lightkey can really do, then build the looks from the results. A throwaway MIDI sender stands in for AmpX, so notes AmpX can't send yet can be tested on exact beats. AmpX's part gets its own plan after Task 2, because its notes depend on what that finds.

**Tech Stack:** Lightkey 6.2.1, CoreMIDI (Swift script), Art-Net recorder, ffmpeg for video

**Spec:** `docs/superpowers/specs/2026-12-28-lights-looks-design.md`

## Global Constraints

- Never edit `~/Documents/Lightkey Project.lightkeyproj`. Work in `~/Documents/Lightkey Looks.lightkeyproj`.
- MH2's green laser (channel 23), and both heads' auto and reset channels, stay as they are now.
- Never tilt a beam down to face height.
- Strobe only in Build end and Fill, at most 4 beats at a time. Tell the user before every strobe test.
- At most 24 channels.
- Notes 60 to 67 keep their meaning. New: 68 Drop B, 69 Build end, 70 Fill, 71 Psytrance. 72 Vocals comes later.
- Don't stop the user's `lightkey_bridge.py`. Ask before taking over the mouse, and tell the user when it's free.
- Set a multiplier before its look starts. Smooth movements off.
- No AmpX code changes. Scripts stay in the session's scratchpad.

## Review Focus

1. **A note arrives just before or after its beat:** the accent still starts on that beat. Task 2.
2. **The tempo changes during a look:** curves stay on the beat. Task 2.
3. **An accent ends:** the look under it is back at once, with no dark gap. Task 2 and Task 4.
4. **No strobe is on when a build ends:** pulses remain, no strobe. Task 4.
5. **Drop A and B swap without a break between them:** neither head crosses the room in a jump that MH1 can't finish. Task 3.

---

### Task 1: A safe copy and a stand-in for AmpX

**Produces:** `sim <bpm> <script>`, a virtual source named `AmpX` that sends Start, 24 clocks a beat and notes. Script items: `<beat>:<note>+`, `<beat>:<note>-`, `<beat>:bpm=<value>:<beats to get there>`. It prints each note's host time on the recorder's clock.

- [ ] **Step 1:** Save the open project under the new name with Lightkey's Save As, and check that the original's modification time didn't change.
- [ ] **Step 2:** Turn off Playback ▸ Lights in AmpX, so only one source is named `AmpX`.
- [ ] **Step 3:** Write `sim` in the scratchpad, sending each event about 20 ms early with its exact timestamp, as AmpX does. Stopping it sends Stop and releases every held note.
- [ ] **Step 4:** Run `sim 139 "0:62+ 16:64+ 16:62- 32:64-"`. Expected: Lightkey shows 139 bpm, and the recorder shows Groove for 16 beats, then Drop.

### Task 2: Find out what works

Record DMX for every test. Tests 5 to 7 also need the user to film or look.

| # | Test | Passes when | If not |
|---|---|---|---|
| 1 | An 8-beat figure-eight on both heads from a pan curve and a tilt curve, 130 to 139 bpm over 8 beats | Each end of the pan is within 40 ms of its beat, before, during and after the change | Use sequences with Move steps |
| 2 | An 8-beat sequence on note 69, sent on beats 1, 3 and 4 of a bar, five times each | Step 1 starts within 50 ms of the note's beat, 15 of 15 | Try quantization off, then stop and ask the user about two notes |
| 3 | Cues with priorities 5, 6, 7, 8 and 9 that set the same property | The highest wins, and the lower one is back within 100 ms when it ends | Use separate Live pages with priorities |
| 4 | A color cue over a look | Color changes, movement and brightness don't restart | Put both palettes in separate looks |
| 5 | Pan and tilt of both heads, steps of 8, 16 and 33 at full speed | A time for each step, from video | |
| 6 | Strobe at four speeds for 4 beats each, the 8 patterns, pattern shake, LED strip, dot rotation at four speeds | The user has picked what looks good | |
| 7 | Lowest tilt that keeps both beams above head height across the whole pan range | A tilt limit for each head, set in Lightkey | |

- [x] **Step 1:** Tests 1 to 4, without the user. Delete the test cues afterwards.
- [ ] **Step 2:** Tell the user about the strobe, then do tests 5 to 7 in one filmed run of about 3 minutes.
- [ ] **Step 3:** Add the results to the spec under `## What the lights can do`, and show the user anything that changes the design.
- [ ] **Step 4:** Commit `docs(lights): record what the lights can do`.

### Task 3: The looks

Keep the note of each existing look. Priorities: Groove, Build, Drop A and Drop B 5, Psytrance colors 6, Break 7, accents 8, No strobe 9. Techno's colors live in the looks themselves, so they show without a note. All tilts stay above Task 2's limit.

| Cue | Note | Pan | Tilt | Light |
|---|---|---|---|---|
| Groove | 62 | Curve, 8 beats a round, today's Groove width, mirrored | Curve, 4 beats a round | Red and white, changing every 4 beats, slowest dot rotation |
| Build | 63 | Every beat, the widest swing MH1 finishes in 0.35 s | Fixed | Red, today's pulse |
| Drop A | 64 | Today's Drop sweep, ×2 | Fixed | Heads flash in turn, one beat each. MH2 changes color on the beat, MH1 every 4 beats |
| Drop B | 68 | Every beat, Build's width, around Drop A's center | Every 2 beats, small | Both on, fast dots, the shaking pattern picked in Task 2 |
| Break | 65 | Curve, 16 beats a round, Drop's width | Curve, 16 beats, from the center up to the ceiling | Deep blue, the pattern picked in Task 2, slow dots |
| Psytrance colors | 71 | – | – | Green, magenta, cyan and violet. MH2 every beat, MH1 every 4 beats |

- [x] **Step 1:** Build the six cues, each with a button in the control panel, and the triggers for 68 and 71 from source `AmpX`.
- [x] **Step 2:** Run each look for 16 beats with `sim` at 130 and at 155. Expected: every pan end is within 40 ms of its beat, and nothing goes below the tilt limit.
- [x] **Step 3:** Run `64` to `68` and back every 32 beats, without and with 71. Expected: the brightness never reaches 0 at a change, and the first swing is no wider than Drop A's.
- [x] **Step 4:** Save, and check in the file that the old notes still start the same cues.

### Task 4: The accents

| Cue | Note | Content |
|---|---|---|
| Build end | 69 | Both heads to the center. Beats 1 to 4: white pulses on half beats. Beats 5 to 7: strobe. Beat 8: dark |
| Fill | 70 | White on MH2 with the strobe picked in Task 2. No movement |
| Bass swap | 67 | Skip unless Task 2 shows that a short note can swap both heads' colors until the next look *(the spec's effect; the note is already optional)* |
| No strobe | – | A button that holds both shutters open. Off at startup |

- [ ] **Step 1:** Build the cues, buttons and triggers.
- [ ] **Step 2:** Run `sim 150 "0:63+ 24:69+ 32:64+ 32:63- 32:69- 60:70+ 64:68+ 64:64- 64:70-"`. Expected: dark for beat 31 only, Drop at full brightness within 50 ms of beat 32, and strobe values only in beats 28 to 30 and 60 to 63.
- [ ] **Step 3:** Repeat with **No strobe** on. Expected: no strobe value on either head, and the pulses are still there.
- [ ] **Step 4:** Send Stop and release in the middle of Build end. Expected: dark and no strobe within 1 s.

### Task 5: Tune with the user

- [ ] **Step 1:** Stop `sim` and turn AmpX's Lights back on. Play *Orbit Motion* and *Jinki*. AmpX sends the old notes, and Drop B, Build end, Fill and Psytrance are pressed by hand in Lightkey.
- [ ] **Step 2:** The user films, clapping first, about 2 minutes a track. Measure MH1's swings as in the earlier rounds. Expected: it finishes them in every look.
- [ ] **Step 3:** Ask the user which looks to change, change them, and repeat until they're happy.
- [ ] **Step 4:** Record the final settings of every cue in the spec, and commit `docs(lights): record the new looks`.
- [ ] **Step 5:** Ask whether the new project should replace the old one. Then write the plan for AmpX's notes 68 to 71.
