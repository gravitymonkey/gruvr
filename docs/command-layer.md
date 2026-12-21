# Plan: the command layer

Every change a person can make in grüvr becomes a typed **command**. The buttons, knobs and
menus send commands, and later so can an AI, an MCP server or Shortcuts. One path for every
change gives us undo, a readable "what changed" line, and one place to validate input.

**Scope:** the commands, applying them, undo, and moving the UI onto them. **Not in scope:**
the AI itself, MCP or Shortcuts, project save/open, and export (it needs a file destination,
so it gets its own design later).

## The commands

`enum Command: Codable, Equatable, Sendable` in `GruvrUI`. Bars and beats are counted from 1,
as on the panel.

| Group | Commands |
|---|---|
| Chords | `setProgression(text)`, `setChord(bar, beat, chord)`, `setBars(n)` |
| Song | `setTempo(bpm)`, `setSwing(amount)`, `setKey(text)`, `setVariation(amount)` |
| Styles | `setBassStyle(style?)`, `setHornStyle(style)`, `setHornVoicing(voicing?)`, `setDrumStyle(style?)` (nil = Any) |
| Takes | `refresh(part)`, `refreshAll`, `back(part)`, `forward(part)` |
| Mixer | `setLocked(part, on)`, `setMuted(part, on)`, `setSoloed(part, on)` |
| Transport | `play`, `stop`, `setLoop(on)` |

JSON uses a `type` field in snake_case, e.g. `{"type": "set_tempo", "bpm": 92}`, so the same
shape works as an AI tool call.

## How commands are applied

A new `Controller` (`@MainActor @Observable`) owns the `GrooveDocument` and the `Player`, so
transport commands live beside the rest. `RootView` holds a controller instead of the two.

`controller.perform(_ commands: [Command]) -> Outcome`:

1. **Validate first, all or nothing.** Out-of-range values are rejected with a reason rather
   than clamped: tempo 40–240, swing 0–0.5, variation 0–1, bars from `barChoices`, chords
   that the parser reads. If any command fails, nothing changes. A reason is more useful to
   an AI than a quiet clamp; the UI controls already stay in range.
2. **Apply as one batch.** The document holds off regenerating until the batch ends, so
   "new chords, 12 bars, Half-time drums" generates once, not three times.
3. **Report what changed.** `Outcome` lists one plain line per change ("Tempo 100 → 92",
   "Drums: Half-time", "New horn take (3)") for the panel, an AI's reply and tests.

## Undo

The document gets a `DocumentState` snapshot (`Codable`): chords, bars, settings, styles and
every part's take history and lock/mute/solo. Restoring a snapshot brings back exactly the
same notes, because takes are seeds. Each `perform` that changes something records the
snapshot from before it, so ⌘Z and ⇧⌘Z undo and redo whole batches, whichever way they came
in. Play, stop and loop aren't undoable. Knobs send one command when released, not one per
step of a drag. The same snapshot, as JSON, is what an AI will later read as "the current
state", alongside each part's summary line.

## Steps

Each step lands with its tests and leaves the app working. All six are done:
`Command.swift`, `DocumentState.swift`, `Controller.swift` (with undo), the panel on
commands with `PanelKeys.swift`, and `CommandSchema.swift` with `StateReport.swift`.

1. **`Command` and its JSON.** Every case round-trips through JSON; the encoded `type`
   names are fixed by a test, since an AI and saved files will depend on them.
2. **`DocumentState` snapshots.** Restoring a snapshot gives an identical arrangement,
   including after refreshes, back/forward and length changes.
3. **`Controller.perform`.** One test per command; an invalid command in a batch leaves
   everything unchanged; a batch regenerates once; the change lines read right.
4. **Undo and redo.** Undo after a batch restores the snapshot; redo reapplies it. The
   ⌘Z and ⇧⌘Z menu items moved to step 5: until the panel sends commands its changes
   don't reach the undo history, so undo from the menu would skip back past them.
5. **Move the UI onto commands.** Every key, knob and menu calls `perform`. The existing
   app tests keep passing, then a check by hand in the running app. Add ⌘Z and ⇧⌘Z to the
   Edit menu here, leaving text fields their own text undo while they're being edited.
   This also makes the SPEC §9 shortcuts easy (B, H and D to refresh a part); add them here.
6. **Ready for an AI.** A JSON schema per command, generated from one place and tested to
   cover every case, plus `controller.stateJSON()`. With this, the AI step is just a
   prompt, a network call and the text field.
   `CommandSchema.batch` is the input of one tool, `{"commands": [...]}`; tests check
   every command against it and that its limits match the controller's.
   `controller.stateJSON()` reports values in the commands' own names and units, plus
   each part's summary line and what ⌘Z would take back. Not yet checked against any AI
   provider's rules for tool schemas; do that in the AI step.

## Decisions to confirm

- **Reject vs clamp** out-of-range values (planned: reject, with a reason).
- **What undo covers** (planned: everything except play, stop and loop; mute and solo
  included).
