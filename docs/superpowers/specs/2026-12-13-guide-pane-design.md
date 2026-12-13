# Guide pane: free-form text with Send to a target window

## Goal

Replace the phrase rows under the partial box with one free-form text pane, in
the manner of an Acme guide file: stored command lines that can be edited in
place and sent to another window with one gesture. Talkie remembers the last
window the user worked in, shows its title, and Send delivers the text there.

Decisions marked (call) were made by the spec author and not confirmed by John.

## Scope / Non-goals

In scope:

- A Tk `text` widget replacing the `entry` + `Copy` rows in `src/phrases.tcl`.
- Tracking the target window and showing its title.
- Send: copy to CLIPBOARD, raise the target, type the text.
- Tab added to the characters `uinput::type` can type.

Not in scope:

- Button 2 for anything. It is hard to press on a wheel mouse.
- The Sam command language and `Edit`.
- Running shell commands from the pane. Send only moves text.
- A keyboard gesture for Send. uinput keys pick up any modifier still held, so
  Ctrl-Return would type control characters into the target.
- Typing non-ASCII text. The pane is for commands and plain English.
- Moving TkX into `jbr.tcl`. That is separate work (call: build against
  wider's copy now; the move later changes one `auto_path` line here).
- Not yet decided, so not built: an editable tag line of command words,
  `Put`/`Get` against a named file, and the `|` `<` `>` pipe prefixes.

Anti-goal: Send must never type into Talkie's own windows.

## Data model

- `::config(phrases)`: unchanged. A Tcl list of strings, one per line of the
  pane, trailing empty lines dropped. Existing saved lists load as lines with
  no migration. (call: keep the key and the file name `src/phrases.tcl`.)
- Target: the X window id of the last active window whose `_NET_WM_PID` is not
  Talkie's `[pid]`, or empty when there is none. Held in memory only.
- `::phrases_target_title`: the target's title, or `none`. Drives the label.

## Behavior contract

**Pane.** One `text` widget, 10 lines tall, `-undo 1`, with a vertical
scrollbar, in the grid cell the rows occupy today (row 1 of `.`). Above it, a
one-line label reading `Target: <title>`. Loads from `::config(phrases)` at
startup. Every edit writes the list back to `::config(phrases)`, and the
existing config trace saves it.

**Target tracking.** A timer in the phrases module runs every 200 ms (call:
its own `after` loop, since `engine::update_ui` only fires while audio runs).
Each tick reads `TkX::active_window`. A reading of `0x0` or of a window owned
by Talkie's pid is ignored and the previous target is kept. Any other window
becomes the target. The tick also clears the target when its window no longer
appears in `TkX::list_windows`. The label follows the target.

**Send.** The gesture is a button 3 click in the pane. The text sent is the
selection when one exists and the click lands in it, otherwise the whole
logical line under the pointer, without its newline. Empty text is a no-op.

Steps, in order:

1. Put the text on CLIPBOARD, as `phrases_copy` does today.
2. If there is a target, call `TkX::activate_id` on it.
3. Wait until `TkX::active_window` reports the target, checking every 20 ms
   for up to 500 ms, without blocking the event loop.
4. Type the text through the output worker's `::output::worker::type_text`.

No newline is added to what is typed (call). A one-line Send leaves the command
at the prompt for the user to run. A multi-line selection types its interior
newlines as they are.

**Typed characters.** `uinput_type_char` (`src/uinput/uinput.tcl:121-190`)
maps US-layout printable ASCII and newline. This work adds Tab. Any other
character is still dropped by uinput without notice, so the typed text can
differ from the pane text for non-ASCII input. CLIPBOARD always holds the
exact text. The README states the limit.

Send must not call `::output::type_async`, because that logs the text to
`::feedback::inject` as dictation.

## Failure contract

- `package require TkX` fails at startup: the label reads `Target: none
  (TkX not loaded)`, no timer runs, and Send does step 1 only.
- No target, or the target is gone at Send time: step 1 only.
- The target does not become active within 500 ms: step 1 only, nothing is
  typed, and the label shows `Target: <title> (not raised)` until the next tick
  that changes it.
- Output worker not initialized: `type_text` already logs and returns. Step 1
  has still happened.

None of these raise an error dialog.

## Binding constraints

- Measured sizes: `src/phrases.tcl` 148 lines, `src/tests/phrases.test` 239,
  `src/ui-layout.tcl` 353, `src/talkie.tcl` 222, `src/output.tcl` 281. The repo
  enforces no size cap and has no commit hooks or `scripts/pre-land`.
- Gate: `cd src/tests && ./run-tests.sh` passes.
- TkX is the critcl package built at `~/src/wider/tkx/lib/TkX` (Tcl 9, links
  `-lX11 -lXext -lXrender`). Talkie adds `$HOME/src/wider/tkx/lib` to
  `auto_path` beside the existing `thread3.0.5` entry in `src/talkie.tcl:38`
  and requires it inside `catch`. No TkX source is copied into Talkie.
- TkX commands used, with their real shapes:
  - `TkX::active_window` returns `0x<hex>`, `0x0` when none.
  - `TkX::activate_id <id>` sends `_NET_ACTIVE_WINDOW` and returns at once.
    Activation is asynchronous, hence step 3.
  - `TkX::get_props <id>` returns a dict with `pid` (0 when unset).
  - `TkX::list_windows` returns dicts with `id` and `title`.
- All TkX calls go through procs in the phrases module so tests can replace
  them without an X display.
- The window id in `_NET_ACTIVE_WINDOW` is Tk's wrapper, not `winfo id .`.
  Identify Talkie's windows by pid only.
- X11 only. Session is XFCE on X11.
- Typing runs on the output worker thread. The main thread reaches it with
  `::worker::send_async`.
- README's phrase macros section is rewritten in the same commit as the code.

## Testing

In `src/tests/phrases.test`, replacing the row tests, with TkX and the output
worker stubbed:

- saved list loads as lines; edits write the list back; trailing empties dropped
- list with empty middle elements round-trips
- tick: foreign window becomes target; own-pid window ignored; `0x0` ignored
- tick: target missing from window list clears target and label
- label text follows the target title
- Send with no selection sends the line, without newline
- Send on an empty line does nothing
- Send sets CLIPBOARD in every case below
- button 3 inside a selection sends the selection; outside it sends the line
- Send with target: activates, waits for active, then passes exactly the text
  to `type_text`
- `uinput::type` emits a Tab key for a tab character
- Send with no target: nothing typed
- target not active within 500 ms: nothing typed, label shows `(not raised)`
- TkX not loaded: label text, no timer, Send copies only
- Send does not call `::feedback::inject`
