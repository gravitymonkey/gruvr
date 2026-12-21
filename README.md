# grüvr

![grüvr playing an 8-bar progression](docs/screenshot.png)

grüvr is a macOS app that writes funk parts for you. Type in a chord progression and it
generates a **bass line**, a **horn section** (trombone, alto sax and trumpet) and a **drum
part** that lock together. Play them through the Mac's built-in instruments, keep the takes
you like, re-roll the ones you don't, and export the result as MIDI for your DAW.

---

## Using grüvr

### 1. Enter your chords

Type a progression into the **Chord pattern** strip and press Return. Separate bars with `|`:

```
Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7
```

Within a bar:

| You type | You get |
|---|---|
| one chord: `Em7` | the chord for the whole bar |
| two chords: `Em7 A7` | one on beat 1, one on beat 3 |
| four entries: `Dm7 . G7 .` | one per beat; `.` or `-` holds the chord before it |
| nothing | the previous bar's chord carries on |

You can also edit single beats in the **Bar** cells under the strip. An empty cell shows the
chord it carries, dimmed. Anything grüvr can't read turns red and tells you why.

grüvr understands these chord symbols, on any root (`C`, `F#`, `Bb`, …):

- minor: `m`, `m6`, `m7`, `m9`, `m11`
- dominant: plain triads (`C`), `7`, `9`, `13`, `7sus4`
- major: `maj7`, `maj9`, `6`
- half-diminished: `m7b5`, `dim`
- slash chords like `C7/E` are accepted; for now the bass ignores the note after the slash

### 2. Set up the song

Across the top of the panel:

- **Tempo:** type a BPM (40–240) or nudge it with the arrows.
- **Swing:** drag the knob up or down, from straight (0%) to heavy swing (50%).
  Double-click a knob to reset it.
- **Bars:** the section length, 4 to 32 bars. Your chords are kept when you change it.
- **Key:** a label such as `E MIN`. It names the exported file's first track and doesn't
  change the notes.
- **Variation:** from **Tight** to **Loose**. Tight repeats a 4-bar riff with a fill only at
  the end of the section, the way a band would play it. Loose changes more from bar to bar
  and fills more often.

Tempo and swing only change how the parts play. Chords, bars and variation rewrite the
parts, and the **Busy** light shows while grüvr works.

### 3. Shape each part

Each part has its own strip on the left, beside its lane in the piano roll:

- **Refresh** generates a new take of that part.
- **◀◀ / ▶▶** step back and forward through the takes you've had (the last 100). **Take**
  shows where you are. Every take can be brought back exactly.
- **Lock** keeps the part as it is when you press **Refresh all**.
- **Mute** silences the part; **Solo** plays only the soloed parts.
- **Style** picks the kind of part, or **Any** to let grüvr choose on each refresh:
  - Bass: Sparse, Finger, Slap, Chromatic
  - Horns: Stabs, Call-and-response, Chords + punch
  - Drums: Tight, 16th hats, Ghost notes, Half-time, Four on the floor, Sparse

  The first drum take is always the tested Tight pattern.
- **Voicing** (horns only) picks how the three horns stack each chord: Close (3rd, 5th, 7th),
  Cluster (7th, 9th, 3rd, or 13th, 7th, 3rd), Close 9 (5th, 7th, 9th), or **Any**. Changing
  it keeps the take's rhythm.

The line under each strip describes the current take. **Refresh all** (top right) re-rolls
every part that isn't locked.

### 4. Listen

- **Play / Stop**, or the space bar.
- **Loop** repeats the section; turn it off to stop at the end.
- The piano roll shows every part, with a chord lane on top. While playing it follows the
  playhead a page at a time, and the **Step** lights show where you are in the bar.

### 5. Export

**Export** (or ⌘E) saves the arrangement as a Standard MIDI File, starting in your
Downloads folder. The file has the tempo and chord names as markers, and a track per
instrument: bass, the three horns, and drums on channel 10. Light up **Split** first to
get one file per part instead (`… bass.mid`, `… horns.mid`, `… drums.mid`). Every part is
exported, muted or not.

Click the boombox at the bottom of the window to visit the project on GitHub.

### 6. Use it with an AI

You can ask an AI app you already use to change the song that's open in grüvr: "half-time
drums, swing it a bit, new horn line". grüvr comes with a small MCP server,
`gruvr-mcp`, inside the app. Your AI app starts it, and it passes the AI's requests to the
open grüvr. It needs macOS 15 or later, and grüvr must be open.

- **What the AI can do:** read the song (settings, chords, each part's style and a one-line
  summary of what it plays), change anything on the panel, make new takes, play and stop,
  and undo and redo. It can't hear the music, and it can't export or save.
- **You stay in charge:** each AI change shows on the panel's display for a few seconds,
  and ⌘Z takes it back in one step, like a change of your own.
- **The helper's path:** if grüvr is in Applications, it's
  `/Applications/grüvr.app/Contents/Helpers/gruvr-mcp`. Use that path below, changed to
  wherever your copy of grüvr is.

**Claude Code.** Run this once, then start a new Claude Code session:

```bash
claude mcp add --scope user gruvr -- "/Applications/grüvr.app/Contents/Helpers/gruvr-mcp"
```

**Claude Desktop.** Open **Settings ▸ Developer ▸ Edit Config**, add this to
`claude_desktop_config.json`, and restart Claude Desktop:

```json
{
  "mcpServers": {
    "gruvr": {
      "command": "/Applications/grüvr.app/Contents/Helpers/gruvr-mcp"
    }
  }
}
```

If the file already has an `mcpServers` section, add the `gruvr` entry inside it.

**Codex.** Run this once:

```bash
codex mcp add gruvr -- "/Applications/grüvr.app/Contents/Helpers/gruvr-mcp"
```

Or add it to `~/.codex/config.toml` yourself:

```toml
[mcp_servers.gruvr]
command = "/Applications/grüvr.app/Contents/Helpers/gruvr-mcp"
```

**ChatGPT (the desktop app for Mac).** It shares Codex's MCP settings, so if you've added
grüvr to Codex it's already there. Otherwise open **Settings ▸ MCP servers**, add a server
named `gruvr`, choose **STDIO**, and enter the helper's path as the command. ChatGPT on the
web can't start programs on your Mac, so it can't use grüvr. OpenAI's
[MCP guide](https://learn.chatgpt.com/docs/extend/mcp) has the current details.

Then ask for something, such as "make the drums half-time and give me a new bass take". If
grüvr isn't open, the AI is told to ask you to open it.

---

## Building grüvr

### Requirements

- macOS 14 or later
- Xcode 16 or later (Swift 6)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), which makes the Xcode project:
  `brew install xcodegen`

### Build and run the app

```bash
cd GruvrApp/App
xcodegen generate
open Gruvr.xcodeproj
```

Then choose the **grüvr** scheme and press ⌘R. To build from the command line instead:

```bash
cd GruvrApp/App
xcodegen generate
xcodebuild -project Gruvr.xcodeproj -scheme grüvr -configuration Release -derivedDataPath ../.build/xcode build
open "../.build/xcode/Build/Products/Release/grüvr.app"
```

The Xcode project isn't checked in. Run `xcodegen generate` again after changing
`GruvrApp/App/project.yml` or adding app files.

### Run the tests

```bash
cd GruvrEngine && swift test
```

```bash
cd GruvrApp && swift test
```

### The command-line tool

The engine has a small CLI that writes takes as `.mid` files, handy for auditioning in a DAW:

```bash
cd GruvrEngine
swift run -c release gruvr "Em7 | A7 | Em7 | A7" --takes 8 --bpm 100
```

See `swift run gruvr --help` for every option.

### What's where

| Folder | What it holds |
|---|---|
| `GruvrEngine/` | The generators as a Swift package with no UI or audio code, its tests and the CLI |
| `GruvrApp/` | The SwiftUI app: the `GruvrUI` library, `GruvrCommands` (the commands, their schemas and the state report, shared with the MCP helper) and `App/` (entry point, icon, XcodeGen spec) |
| `GruvrMCP/` | `gruvr-mcp`, the helper an MCP client such as Claude Code runs to drive the open grüvr (see `docs/mcp.md`). Needs macOS 15 |
| `SPEC.md` | The musical rules and how the app should behave |
| `reference/` | The original Python implementation the engine was ported from |
| `fixtures/`, `history/`, `best_midi/` | Test targets, listening-test ratings and the best-rated takes |

The app icon is rendered from `GruvrApp/App/AppIcon.svg`. To change it, edit the SVG and
re-render the PNGs in `Assets.xcassets/AppIcon.appiconset` (for example with
`rsvg-convert`, from `brew install librsvg`).
