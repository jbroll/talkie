# Phrase macros — report

## Implemented
- New `src/phrases.tcl` with `phrases_init`, `phrases_build`, `phrases_add_row`,
  `phrases_fit_height`, `phrases_on_return`, `phrases_on_edit`,
  `phrases_sync_config`, and `phrases_copy`.
- Phrase area is gridded below the existing main layout (`::partial` area), with
  entry + Copy button rows, one empty trailing row, Return-to-commit/append,
  middle-row focus advance, 10-row visible canvas, vertical scrollbar past ten
  rows, and mousewheel / Button-4/5 scrolling.
- Copy uses `clipboard clear -displayof .` then
  `clipboard append -displayof . -- $text`; empty rows are a no-op.
- Every entry edit syncs to `::config(phrases)` through a textvariable trace, so
  the existing `config_save` trace persists it. Trailing empty UI rows are
  stripped; empty middle slots are kept.
- Added `phrases {}` to `config_load` defaults and the UI config defaults.
- `src/talkie.tcl` sources `phrases.tcl` and calls `phrases_init` after config
  load.
- New `src/tests/phrases.test` plus a `default-phrases` assertion in
  `config_defaults.test`.

## TDD evidence
- RED: `DISPLAY=:109 tclsh phrases.test` →
  `couldn't read file ".../src/phrases.tcl": no such file or directory`
  (expected: implementation file absent).
- GREEN: `DISPLAY=:109 tclsh phrases.test` →
  `phrases.test: Total 10 Passed 10 Skipped 0 Failed 0`
- Focused config: `config_defaults.test: Total 9 Passed 9 Failed 0`
- Full suite: `./run-tests.sh --no-npu` →
  `all_tests.tcl: Total 163 Passed 160 Skipped 3 Failed 0` (3 skips are NPU).

## Files changed
- `src/phrases.tcl` (new)
- `src/tests/phrases.test` (new)
- `src/config.tcl`
- `src/ui-layout.tcl`
- `src/talkie.tcl`
- `src/tests/config_defaults.test`

Commit: `ff670cc feat: editable phrase macro rows with clipboard copy`

## Self-review
- Trailing empty row is UI-only and not stored; init also normalizes stored
  trailing blanks.
- Copy path verified with a mocked `clipboard` command and exact arguments.
- JSON round-trip of `{one {} three}` preserves the empty middle slot.
- No separate save path added; persistence relies on the existing config trace.

## Notes
- The installed jbr layout package does not ship `layoutscroll.tcl` on this
  machine (`package require jbr::layout::scroll` fails), so `phrases.tcl` uses
  an equivalent small canvas/inner-frame scroll container with the same Linux
  mousewheel and Button-4/5 behavior.
