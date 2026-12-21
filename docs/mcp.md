# Plan: driving grüvr from an AI over MCP

You talk to an AI you already use, such as Claude Code or Claude Desktop, and it changes the
grüvr that's open on your Mac: "half-time drums, swing it a bit, new horn line". The
conversation, the model and the billing stay in that app. grüvr needs no API key, no
network code and no text box.

This replaces the "AI step" that followed the command layer (`docs/command-layer.md`). It
uses that layer as it is: commands, all-or-nothing batches, undo, the command schemas and
the state report.

**Not in scope:** export and save over MCP (they need a file destination, as in the command
plan), letting the AI hear the audio, access from another machine, and an HTTP transport.

## How it fits together

```
Claude Code / Desktop ──MCP over stdio──▶ gruvr-mcp ──local socket──▶ grüvr (running)
                                          (helper)                     Controller.perform
```

An MCP client starts its servers itself, as separate programs, but the changes must land in
the grüvr you have open. So there are two pieces:

- **`gruvr-mcp`**, a small command-line helper. The client starts it and speaks MCP to it
  over standard input and output, which every MCP client supports. It's built on the
  official MCP Swift SDK (`modelcontextprotocol/swift-sdk`: `Server`, `addTool`,
  `StdioTransport`).
- **A local socket in the app.** The helper passes each tool call to the running app and
  hands back its answer. The socket is a file in `~/Library/Application Support/grüvr/`,
  readable only by you, so nothing on the network can reach it. (The app isn't sandboxed; if
  it ever is, the socket moves into a shared container.)

## The tools

| Tool | Does | Built on |
|---|---|---|
| `get_state` | The song as JSON: settings, chords, each part's style, take and summary | `controller.stateJSON()` |
| `apply_commands` | Applies a list of commands as one change, or refuses all of it with a reason | input schema `CommandSchema.batch`, `controller.perform` |
| `undo` | Takes back the last change, from the panel or the AI | `controller.undo()` |
| `redo` | Puts it back | `controller.redo()` |

`apply_commands` returns the change lines ("Drum style: Half-time", "New horns take (2 / 2)")
followed by the new state, so the AI sees the result without another call. A refusal comes
back as a tool error carrying the reason, so the AI can fix its list and try again. The tool
descriptions tell the AI to read `get_state` before changing anything, that bars and beats
count from 1, and that it can't hear the music: it works from the chords, styles and each
part's summary line.

State is a tool rather than an MCP resource, because every client supports tools.

## Steps

Each step lands with its tests and leaves the app working. Done so far: 1 (`GruvrCommands`), 2 (`Link.swift`,
`LinkHandler.swift`) 3 (`UnixSocket.swift`, `LinkServer.swift`), 4 (the `GruvrMCP` package), 5 and 6. The plan is complete.

1. **Split out `GruvrCommands`.** A new library in the `GruvrApp` package, with no AppKit,
   audio or main actor, that holds what both the app and the helper need: `Command`,
   `CommandSchema` and `JSONValue`, the `StateReport` types, `Part` and `HornStyle`, and the
   limits (bars, tempo, swing, variation) that the controller and the schemas both read. The
   app imports it, and its tests move with it. Nothing changes in the app's behaviour; all
   the existing tests keep passing. The JSON Schema checker the tests used is now
   `JSONValue.violations(of:)` in the library, so the helper can use it too.
2. **The link's messages and their handling in the app.** One JSON request per line, one
   JSON answer per line: `get_state`, `apply_commands`, `undo`, `redo`, plus `hello`, which
   reports the app's version so a mismatched helper can say so. A handler on the main actor
   turns a request into a call on the controller. An AI change is wrapped in its own undo
   group (a panel click gets one from its event; a socket request doesn't), so ⌘Z takes it
   back in one go. Tested without sockets, using the stand-in transport and a real undo
   manager.
   As built: the controller opens that group itself, only when it registers an undo and
   nothing has opened one, so a refused or no-op batch leaves no empty undo step (which
   would make the next ⌘Z do nothing). Undo and redo from the AI go through the window's
   undo manager, so they share one history with the Edit menu. Each answer carries the
   state after the request, once any parts it changed have been regenerated, so the summary
   lines describe the new parts.
3. **The socket server in the app.** It listens while grüvr is open and removes a socket
   file left over from a crash. One request at a time, answered in order. When an AI change
   lands, the panel's message display shows its change lines for a few seconds, so you can
   see what came in. Tested with a real socket at a temporary path.
   As built: the socket is `~/Library/Application Support/grüvr/mcp.sock` (file 0600, folder
   0700), or `$GRUVR_SOCKET` if set. A socket file that answers belongs to another copy of
   grüvr, which keeps it; the panel then says "MCP off". The socket code and a small
   blocking `LinkClient` live in `GruvrCommands`, for the helper to reuse. Found by hand: a
   window's undo manager groups by event, so AI changes with no event between them piled
   into one undo; the controller now turns that off while it opens its own group.
4. **The `gruvr-mcp` helper.** Its own package (`GruvrMCP`), because the SDK needs macOS 15
   and the app targets 14. It depends on `GruvrCommands` and the SDK and registers the four
   tools. If grüvr isn't open, a tool returns an error saying so (see the decisions below).
   The SDK's README doesn't say how a tool reports an error; check its docs here. Tested
   with a stand-in link, plus one test that drives the real MCP handshake through the SDK's
   in-memory transport.
   As built: SDK 1.0.0. A tool reports a failure by returning `.error(...)` (`isError: true`),
   which the model reads and can correct; thrown `MCPError`s are protocol errors and aren't
   used. The helper decodes the commands itself, so a malformed list never reaches the app,
   and an unknown command or style names the known ones. Each call connects afresh and
   checks `hello`'s link version, so grüvr can be quit and reopened, and a helper from
   another build says so. `get_state` is marked read-only; the others non-destructive
   (everything is undoable). Every tool result is text: the change lines or the refusal,
   then the state as JSON. Tested over the SDK's in-memory transport with a stand-in app,
   and over a real socket with a minimal stand-in server; checked by hand by speaking raw
   MCP to the built binary with grüvr open.
5. **Ship it and set it up.** The app build copies the helper into the bundle
   (`grüvr.app/Contents/Helpers/gruvr-mcp`), so one build gives both. The README gets a
   "Using grüvr with Claude" section: the one-line `claude mcp add gruvr -- <path>` for
   Claude Code and the config entry for Claude Desktop. Then check it by hand in Claude
   Code: ask for changes, watch the panel follow, ⌘Z one back, and ask for something that
   gets refused, such as a tempo of 300.
   As built: a post-build script in `project.yml` runs `swift build -c release` on
   `GruvrMCP` with Xcode's environment cleared (its macOS 14 settings would break the
   macOS 15 package), copies the binary into `Contents/Helpers` and signs it ad hoc; the
   bundle's signature verifies. The helper is built for this Mac's architecture only. The
   README covers Claude Code, Claude Desktop, Codex and the ChatGPT desktop app (which
   shares Codex's MCP settings; ChatGPT on the web can't start local programs). Checked by
   speaking MCP to the bundled helper with grüvr open, then by hand in Claude Code. That
   check found answers describing the old parts (a "Tight" drum summary right after a
   change to half-time), because parts regenerate in the background; answers now wait for
   them.
6. **Check the schema against Claude's tool rules.** Send `CommandSchema.batch` to Claude
   as a tool's input and check that it's accepted and used well: a few typical requests
   should produce valid batches. Adjust the descriptions if the model trips on anything.
   As built: no changes were needed. Every tool schema is valid JSON Schema 2020-12 with an
   object at the top, which is all Claude asks of a non-strict tool (MCP tools aren't
   strict), and Claude Code accepted them. Sample batches check out: a batch using nine
   kinds of command passes; a tempo of 300, an unknown style, an extra field, a bar count
   that isn't a choice, an empty list and swing given as a percentage are all rejected by
   the schema itself. Everyday requests tried by hand in Claude Code ("half-time drums,
   swing it a bit, new horn line" and others) produced good batches.

## Decisions to confirm

- **macOS version.** The SDK needs macOS 15. Planned: the helper requires 15 and the app
  stays at 14. Or raise everything to 15 and keep a single package.
- **When grüvr isn't open.** Planned: the tools return "open grüvr first". Or the helper
  opens grüvr itself and waits for it.
- **The AI controls playback.** Planned: yes, `play`, `stop` and `set_loop` are allowed in
  `apply_commands`, like any other command.
- **Showing AI changes on the panel.** Planned: the change lines show on the panel's
  message display for a few seconds.
