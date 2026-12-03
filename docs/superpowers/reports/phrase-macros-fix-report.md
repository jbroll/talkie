# Phrase macros — review fix report

## Findings addressed
1. `config_save` used `json::dict2json`, which wraps strings in quotes without
   escaping embedded quotes/backslashes and emits numeric-looking strings bare.
   Config files could become invalid JSON or corrupt phrases.
2. `config_load` / `config_reload` had no explicit phrases decoding for the new
   escaped array form vs the legacy Tcl-list-in-a-string form.
3. `src/tests/phrases.test` did not isolate XDG paths or neutralize a possible
   `trace ... ::config write config_save`, so an edit could reach the real
   `~/.talkie.conf`.
4. Tests did not exercise special characters through the real config path or
   assert middle-row Return focus movement.

## Implemented
- `config_save` now builds JSON with `json::write` (guarded `package require`):
  - `::config(phrases)` is emitted with `json::write array-strings` — a JSON
    array of properly escaped strings.
  - `true`/`false`/`null` and canonical JSON numbers stay bare.
  - every other value goes through `json::write string`.
  - file path and trace signature are unchanged.
- Added `config_phrases_decode`: extracts the raw `"phrases"` JSON value and
  feeds it to `json::json2dict`, which correctly decodes both a JSON array
  (new form) and a JSON string (legacy Tcl-list form).
- `config_load` uses the decoder only when the file actually contains
  `phrases`, preserving the previous "missing keys are untouched" behavior.
- `config_reload` uses the same decoder when the external file has `phrases`.
- `phrases.test`:
  - points `XDG_CONFIG_HOME`/`XDG_CACHE_HOME` at a per-PID temp dir;
  - removes any `::config write config_save` trace in `phrases_reset` and
    `phrases_cleanup`;
  - special-character round-trip through real `config_save`/`config_load`
    (`say "hi"`, `C:\temp`, `007`) plus `json::validate` on the saved file;
  - legacy string-form load and both array/legacy `config_reload` tests;
  - middle-Return test asserts focus lands on the next row.

## TDD evidence
- RED (before `config.tcl` changes, after tests were written):
  `DISPLAY=:120 /home/john/bin/tclsh phrases.test`
  → `Total 13 Passed 11 Failed 2`
  - `phrases-config-roundtrip` errored with
    `JSON UNEXPECTED ... at position 5` because `dict2json` wrote
    `"say "hi""` unescaped.
  - `phrases-return-middle` returned focus flag `0` (no mapped/active window
    under bare Xvfb); setup now forces focus onto row 0 first.
- GREEN:
  - `DISPLAY=:120 /home/john/bin/tclsh phrases.test` →
    `Total 13 Passed 13 Skipped 0 Failed 0`
  - `DISPLAY=:120 /home/john/bin/tclsh config_defaults.test` →
    `Total 9 Passed 9 Failed 0`
  - `cd src/tests && ./run-tests.sh --no-npu` →
    `all_tests.tcl: Total 166 Passed 163 Skipped 3 Failed 0` (3 NPU skips).

## Files changed
- `src/config.tcl`
- `src/tests/phrases.test`

## Self-review
- New save output verified by reading a saved file: keys escaped, phrases an
  escaped JSON array, numbers bare; `json::validate` passes and the
  round-trip is byte-identical via Tcl `eq`.
- Empty phrase list writes `[]`; empty middle slots are preserved as `""`
  array elements and load back as empty Tcl list elements.
- Missing `phrases` key does not overwrite an in-memory value on load/reload.
- Tests never touch the real config: XDG is redirected and any save trace is
  removed around each test.
- Full suite passes after the change.

## Concerns
- Legacy files that the old writer already corrupted (unescaped quotes or
  backslashes inside phrases) remain unparseable; backward compatibility covers
  legacy files that are still valid JSON (e.g. space-separated Tcl lists).
