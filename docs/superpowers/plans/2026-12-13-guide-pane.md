# Guide Pane Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the phrase rows with a free-form text pane whose button 3 click sends a line or selection to the last window the user worked in.

**Architecture:** `src/phrases.tcl` is rewritten around one Tk `text` widget. A 200 ms timer records the last active non-Talkie window through TkX. Send copies to CLIPBOARD, raises that window, waits for it to become active, and types through the output worker.

**Tech Stack:** Tcl 9.1, Tk, tcltest, TkX (critcl, installed at `~/lib/TkX`), the existing `uinput` critcl package.

**Spec:** `docs/superpowers/specs/2026-12-13-guide-pane-design.md`

## Global Constraints

- Branch `guide-pane` in `/home/john/src/talkie`. Commit there. Do not land or push: `land` refuses repos without `lefthook.yml`, and this repo has none.
- Gate: `cd src/tests && ./run-tests.sh --no-npu` passes.
- Config key stays `::config(phrases)`, a Tcl list of lines, trailing empty lines dropped. Never write the config file directly. Setting the array element triggers the existing save trace.
- `catch {package require TkX}`. No `auto_path` line and no TkX source in this repo.
- Every TkX call goes through the `phrases_x_*` procs so tests can redefine them.
- Talkie's own windows are identified by `_NET_WM_PID == [pid]` only.
- Send never calls `::output::type_async`.
- Button 2 is bound to nothing. Send is button 3 only.
- Tcl style from `CLAUDE.md`: braced `expr`, `[list]` for command construction, named procs for bind logic, comments only for a non-obvious why.
- Timings: tick 200 ms, activation poll 20 ms, activation timeout 500 ms.
- Label strings, exact: `Target: <title>`, `Target: none`, `Target: none (TkX not loaded)`, `Target: <title> (not raised)`.

## Review Focus

1. A second Send while the first is still waiting for activation. Only the newer text is typed.
2. Text with Tcl-special characters (`echo "$HOME" [x] {y} \z`). It round-trips through `::config(phrases)` and reaches `type_text` byte for byte.
3. A TkX call that throws (window destroyed mid-tick). The tick survives, keeps its previous target, and the timer keeps running.
4. An active window with no `_NET_WM_PID` (pid 0). It is foreign and becomes the target.
5. A very long window title. The label does not change the main window's width.

---

### Task 1: Tab in the uinput character map

**Files:**
- Modify: `src/uinput/uinput.tcl:138-140` (`char_to_key`)

**Model:** `haiku`. One-line edit with the code given.

- [ ] **Step 1: Add the Tab key code**

In `char_to_key`, beside the space case: `case '\t': return 15;` (15 is `KEY_TAB`). `uinput_type_char` already falls through to `char_to_key` for it.

- [ ] **Step 2: Build**

Run: `make -C src/uinput`
Expected: critcl ends with `Done` and no compiler error.

- [ ] **Step 3: Commit**

`git commit -m "feat: type Tab through uinput"` with `src/uinput/uinput.tcl` and any tracked build output under `src/uinput/lib` that changed.

---

### Task 2: Text pane and persistence

**Files:**
- Rewrite: `src/phrases.tcl`
- Rewrite: `src/tests/phrases.test` (keep its header, lines 1-25, and the config JSON round-trip tests that do not touch rows)

**Model:** `sonnet`. Rewrite from prose and tests.

**Interfaces:**
- Produces:
  - `phrases_init` — no args. Destroys and rebuilds `.phrases`, loads `::config(phrases)`. Still called from `src/talkie.tcl:87`.
  - Widgets: `.phrases` frame in grid row 1 column 0 of `.`, sticky `news`; `.phrases.target` label, `-textvariable ::phrases_label`, `-anchor w`, `-width 1`, gridded sticky `ew`; `.phrases.text` text widget, `-height 10 -undo 1 -wrap char`; `.phrases.vsb` vertical `ttk::scrollbar`.
  - `phrases_lines` — returns the pane as a list of lines, trailing empty lines dropped.
  - `phrases_sync_config` — sets `::config(phrases)` to `[phrases_lines]` only when different.
  - `::phrases_label` — initialized to `Target: none`.

- [ ] **Step 1: Write the failing tests** in `src/tests/phrases.test`, all `-constraints tk`:

```tcl
test pane-load "saved list loads as lines" -body {
    phrases_reset {alpha {} gamma}; phrases_init
    .phrases.text get 1.0 end-1c
} -result "alpha\n\ngamma"

test pane-edit-syncs "an edit writes the list back" -body {
    phrases_reset {alpha}; phrases_init
    .phrases.text insert end "\nbeta\n\n"; update
    set ::config(phrases)
} -result {alpha beta}

test pane-special-chars "Tcl-special text round-trips" -body {
    phrases_reset {}; phrases_init
    .phrases.text insert 1.0 {echo "$HOME" [x] {y} \z}; update
    lindex $::config(phrases) 0
} -result {echo "$HOME" [x] {y} \z}

test pane-undo "undo is on" -body {
    phrases_reset {}; phrases_init; .phrases.text cget -undo
} -result 1

test pane-label-width "a long label does not widen the window" -body {
    phrases_reset {}; phrases_init; update
    set w [winfo reqwidth .phrases]
    set ::phrases_label "Target: [string repeat x 400]"; update
    expr {[winfo reqwidth .phrases] == $w}
} -result 1
```

Rewrite `phrases_reset`/`phrases_cleanup` for the new state (no `::phrases_text`, `::phrases_widget`, `::phrases_rows`). Delete the row tests (trailing-empty row, Return handling, Copy button).

- [ ] **Step 2: Run to verify they fail**

Run: `cd src/tests && ./run-tests.sh --no-npu`
Expected: the `pane-*` tests fail.

- [ ] **Step 3: Rewrite `src/phrases.tcl`**

Detect edits with the text widget's `<<Modified>>` event, resetting `edit modified` to 0 in the handler. After loading at init, call `edit reset` so undo cannot empty the pane.

- [ ] **Step 4: Run to verify they pass**

Run: `cd src/tests && ./run-tests.sh --no-npu`
Expected: all tests pass.

- [ ] **Step 5: Commit** `feat: free-form text pane replaces phrase rows`

---

### Task 3: Target tracking, Send, and docs

**Files:**
- Modify: `src/phrases.tcl`, `src/tests/phrases.test`
- Modify: `README.md:27`, `README.md:52`, `README.md:199-200`

**Model:** `sonnet`. Asynchronous wait logic and stubs.

**Interfaces:**
- Consumes: everything Task 2 produces.
- Produces, in `src/phrases.tcl`:
  - `::phrases_tkx` — 1 when `package require TkX` succeeded, else 0. Set at file load.
  - `phrases_x_active` → window id string, `""` when none (`TkX::active_window` returning `0x0`).
  - `phrases_x_pid id` → integer pid, 0 when unset (`dict get [TkX::get_props $id] pid`).
  - `phrases_x_title id` → title string. Raises an error when `id` is not in `TkX::list_windows`.
  - `phrases_x_activate id` → calls `TkX::activate_id`.
  - `phrases_type text` → `::worker::send_async` of `::output::worker::type_text` to the output worker (its name is `::output::worker_name`).
  - `::phrases_target` — id or `""`.
  - `phrases_tick` — one poll, no rescheduling. Updates `::phrases_target` and `::phrases_label`.
  - `phrases_tick_loop` — calls `phrases_tick` inside `catch`, reschedules itself in 200 ms. Started by `phrases_init` only when `::phrases_tkx` is 1.
  - `phrases_pick x y` → the text a button 3 click at widget pixel `x,y` sends: the selection when `@x,y` is inside it, else the logical line at `@x,y` without its newline.
  - `phrases_send text` — the Send steps from the spec. Empty text returns at once.
  - `<Button-3>` on `.phrases.text` bound to `phrases_send [phrases_pick %x %y]` through a named proc.

Behavior the signatures leave open:
- `phrases_tick`: any error from a `phrases_x_*` call leaves target and label unchanged. A target for which `phrases_x_title` raises is cleared and the label becomes `Target: none`.
- `phrases_send` cancels a pending activation wait from an earlier Send before starting its own (keep the `after` id in a global).
- The wait is an `after 20` chain comparing `phrases_x_active` to the target, giving up 500 ms after it started.

- [ ] **Step 1: Write the failing tests.** Add a helper that redefines the stubs and records calls:

```tcl
proc phrases_stub {active pids titles} {
    set ::stub_active $active; set ::stub_pids $pids; set ::stub_titles $titles
    set ::stub_log {}
    proc phrases_x_active {} { return $::stub_active }
    proc phrases_x_pid {id} { dict get $::stub_pids $id }
    proc phrases_x_title {id} { dict get $::stub_titles $id }
    proc phrases_x_activate {id} { lappend ::stub_log [list activate $id]; set ::stub_active $::stub_on_activate }
    proc phrases_type {text} { lappend ::stub_log [list type $text] }
    set ::stub_on_activate $active
}
```

Tests, one per line, each asserting on `::phrases_target`, `::phrases_label`, `::stub_log`, or `[clipboard get]`:

- `tick-foreign`: active `0x10`, pid 77, title `xterm` → target `0x10`, label `Target: xterm`.
- `tick-own-pid`: target `0x10` set, then active `0x20` with pid `[pid]` → target stays `0x10`.
- `tick-none-active`: target set, then active `""` → target unchanged.
- `tick-pid-zero`: active `0x30` with pid 0 → target `0x30`.
- `tick-target-gone`: target `0x10`, remove it from titles → target `""`, label `Target: none`.
- `tick-throws`: `phrases_x_active` redefined to `error boom` → `phrases_tick_loop` returns without error and target is unchanged.
- `pick-line`: pane `one\ntwo`, no selection, `phrases_pick` at the bbox of `2.1` → `two`.
- `pick-selection`: select `1.0 1.2`, pick inside → `on`; pick at the bbox of `2.1` → `two`.
- `pick-empty-line`: pane `one\n\nthree`, pick at the bbox of `2.0` → `""`, and `phrases_send ""` leaves `::stub_log` empty and the clipboard unchanged.
- `send-types`: target `0x10`, `stub_on_activate 0x10`, `phrases_send {ls -la}`, wait with `vwait` on a 100 ms `after` → log is `{activate 0x10} {type {ls -la}}`, clipboard is `ls -la`.
- `send-special`: same with `echo "$HOME" [x] {y} \z` → typed text identical.
- `send-no-target`: target `""` → clipboard set, log empty.
- `send-not-raised`: `stub_on_activate ""`, wait 600 ms → no `type` entry, label `Target: xterm (not raised)`.
- `send-supersedes`: `stub_on_activate ""`, `phrases_send a`, then `set ::stub_on_activate 0x10`, `phrases_send b`, wait 100 ms → exactly one `type` entry, for `b`.
- `send-no-feedback`: define `::feedback::inject` to append to a list; after `send-types` the list is empty.
- `no-tkx`: `set ::phrases_tkx 0`, `phrases_init` → label `Target: none (TkX not loaded)`, no `after` script mentions `phrases_tick_loop` (`after info`), and `phrases_send x` sets the clipboard with an empty log.

- [ ] **Step 2: Run to verify they fail**

Run: `cd src/tests && ./run-tests.sh --no-npu`
Expected: the new tests fail.

- [ ] **Step 3: Implement the Produces list in `src/phrases.tcl`.**

- [ ] **Step 4: Run to verify they pass**

Run: `cd src/tests && ./run-tests.sh --no-npu`
Expected: all tests pass.

- [ ] **Step 5: Rewrite the README text.** Line 27 feature bullet, line 52 file-tree comment, and the `### Phrase macros` section (retitle `### Guide pane`). The section states: free-form text saved to `~/.talkie.conf` on every edit; right-click sends the line under the pointer, or the selection when the click is inside it; Send always copies to the clipboard, and when a target window is known it raises that window and types the text with no trailing newline; the `Target:` label and its four forms; only US-layout ASCII, Tab and newline are typed, so the clipboard is the exact copy; TkX comes from `jbr.tcl` (`make -C ~/src/jbr.tcl/tkx install`) and without it Send only copies.

- [ ] **Step 6: Commit** `feat: send guide pane text to the last active window`

---

### Task 4: Remove working documents

**Model:** `haiku`. File deletion.

- [ ] **Step 1:** `git rm docs/superpowers/specs/2026-12-13-guide-pane-design.md docs/superpowers/plans/2026-12-13-guide-pane.md`
- [ ] **Step 2: Commit** `docs: remove guide pane spec and plan`
