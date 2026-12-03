# Phrase macros brief — clipboard quick-paste list

## Goal
Add an editable phrase list underneath the partial text line in the Talkie main window. Each row has a Copy button that puts that row's text on the X clipboard for normal Ctrl-V pasting (no uinput emulation).

## Requirements

1. **Location**: main window, underneath `::partial` text widget defined in `src/ui-layout.tcl:132-133` (`grid [row .w ...]`).
2. **Row UI**: each row = single-line entry (editable in place) + `Copy` button on right.
   - Copy does: `clipboard clear -displayof .` then `clipboard append -displayof . -- $text`. Empty text = no-op.
   - Must work on X11 (primary target). Just the `CLIPBOARD` selection (Ctrl-V); do not touch PRIMARY.
3. **Dynamic rows**: always exactly one empty trailing row.
   - Pressing Enter (Return) in the last row commits it and appends a fresh empty row, moving focus to the new row.
   - Pressing Enter/Return in a middle row moves focus to the next row, adds nothing.
   - Clearing a middle row leaves it as an empty slot (no collapse, no auto-delete).
4. **Visible size**: phrase area shows 10 rows tall; when >10 rows exist, vertical scrollbar appears (mousewheel + Button-4/5 support on Linux).
5. **Persistence / auto-save**: every edit auto-saves, survives restart.
   - Store as `::config(phrases)` — a Tcl list of strings (may contain `""` for empty middle slots; trailing empty row is UI-only and NOT stored).
   - `src/config.tcl:config_load` defaults must include `phrases {}`; existing `trace add variable ::config write config_save` (`config_trace`) then persists to `~/.talkie.conf` automatically — do not add a save button or separate file.
   - On startup, if `::config(phrases)` is empty/missing, show a single empty row.
6. **No regressions**: `::final` (60x10) and `::partial` (60x2), Start/Stop, Config dialog, transcription traces all unchanged.

## Interfaces
- New procs in `src/ui-layout.tcl` (or a new `src/phrases.tcl` sourced from `src/talkie.tcl` + `src/ui-layout.tcl` — prefer new file to keep ui-layout small):
  - `phrases_init`, `phrases_add_row`, `phrases_on_return <idx>`, `phrases_on_edit <idx>`, `phrases_copy <idx>`, `phrases_sync_config`
- New test `src/tests/phrases.test` (run via `src/tests/run-tests.sh` / tclsh) covering:
  - trailing-empty invariant after init / after Return on last row
  - Return in middle moves focus only (no row added)
  - clearing middle leaves `""` slot, list length unchanged
  - `::config(phrases)` round-trips through `json::dict2json`/`json2dict` (empty middles preserved, no trailing `""` stored)
  - copy path calls `clipboard clear/append` with exact text (mock `clipboard` or check script sent)

## Global constraints (AGENTS.md)
- Tcl/Tk, snake_case procs, `::namespace::variable` globals, no unnecessary comments.
- `config_save` trace already handles disk writes — just `set ::config(phrases) ...`; never write the file directly.
- Verify with `cd src/tests && ./run-tests.sh` (or at least the new test file with tclsh) before reporting done.
