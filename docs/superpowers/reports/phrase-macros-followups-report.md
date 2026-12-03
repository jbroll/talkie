# Phrase macros — follow-up report

## Follow-ups addressed
1. `config_phrases_decode` returned `{}` for legacy bare-number values
   (`"phrases": 123`) because its regex only matched a JSON array or string.
2. `tools/calibrate-vad.tcl ::calibrate::save_threshold` still serialized
   `talkie.conf` with `json::dict2json`, reproducing the unescaped-quote /
   numeric-string corruption fixed for `config_save`.
3. Review minor #4: the real `config_save`/`config_load` round-trip test now
   includes an empty middle slot (`{a {} c}`).

## Implemented
- Removed `config_phrases_decode` and its call sites in `config_load` and
  `config_reload`. `json::json2dict` already decodes JSON arrays to Tcl lists,
  legacy string values to strings, and bare numbers to their string form, so
  `array set ::config` / `dict set new` now carry the decoded value directly.
- Extracted the fixed `json::write` serializer into `src/config_json.tcl` as
  `config_json_encode {pairs}`. `config_save` now calls it, and
  `::calibrate::save_threshold` calls the same proc instead of `dict2json`.
  `config_json.tcl` is sourced by both `src/config.tcl` and
  `tools/calibrate-vad.tcl`, so the standalone calibrator keeps working.
- `src/tests/phrases.test`:
  - new `phrases-config-legacy-number` with `{"phrases": 123}` through
    `config_load`, asserting the value is `123` (length 1, not empty);
  - `phrases-config-roundtrip` now uses `[list {say "hi"} {} {C:\temp} {007}]`
    and asserts length 4, covering empty middles plus special characters.
- `src/tests/vad_calibration.test`:
  - loads tcllib/json;
  - new `save-threshold-escapes-values` writes a config containing
    `say "hi"`, an empty middle, and `C:\temp`, then asserts the file is valid
    JSON, phrases survive, and the threshold is written.

## TDD evidence
- RED (tests written, before implementation):
  - `cd src/tests && /home/john/bin/tclsh vad_calibration.test`
    → `Total 8 Passed 7 Failed 1`; `save-threshold-escapes-values FAILED`
    with `errorCode: JSON UNEXPECTED 13` — `dict2json` emitted
    `"{say "hi"} {} {C:\temp}"` with unescaped quotes.
  - `DISPLAY=:151 /home/john/bin/tclsh phrases.test`
    → `Total 14 Passed 13 Failed 1`; `phrases-config-legacy-number` returned
    `0 0` instead of `1 1` because the hand-rolled decoder matched neither
    an array nor a string.
- GREEN (after implementation):
  - `/home/john/bin/tclsh vad_calibration.test` → `Total 8 Passed 8 Failed 0`
  - `DISPLAY=:152 /home/john/bin/tclsh phrases.test` → `Total 14 Passed 14 Failed 0`
  - `DISPLAY=:153 /home/john/bin/tclsh config_defaults.test` → `9/9`
  - `DISPLAY=:153 /home/john/bin/tclsh calibrate_ui.test` → `6/6`
  - `cd src/tests && ./run-tests.sh` →
    `all_tests.tcl: Total 168 Passed 168 Skipped 0 Failed 0` (20 files).

## Files changed
- `src/config.tcl` (removed decoder, delegate save encoding)
- `src/config_json.tcl` (new shared encoder)
- `tools/calibrate-vad.tcl` (source shared encoder, use it in `save_threshold`)
- `src/tests/phrases.test`
- `src/tests/vad_calibration.test`
- `docs/superpowers/reports/phrase-macros-followups-report.md`

## Self-review
- Manual check: a file containing `{"phrases": 123}` loads as `123`, then a
  `config_save`/`config_load` cycle normalizes it to `["123"]` and keeps it.
- Both writers now emit identical safe JSON: `phrases` as an escaped string
  array, booleans/null and canonical numbers bare, everything else as an
  escaped JSON string.
- `config_json.tcl` is idempotently sourced by config and calibrator; the
  calibrator resolves it the same way it already resolves its C library paths.
- Tests redirect `XDG_CONFIG_HOME` under `/tmp/opencode`; no real config is
  touched.
- Full suite green, output pristine.

## Concerns
- Files already corrupted by the old `dict2json` writer (unescaped quotes)
  remain unparseable; this only prevents new corruption and recovers valid
  legacy JSON forms.
- The shared encoder lives in a new small module rather than inside
  `config.tcl`, because the standalone calibrator must serialize without
  loading the GUI config module.
