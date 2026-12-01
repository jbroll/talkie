# Silence Detector Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the approved silence-detector redesign so room noise stops producing typed whisper hallucinations.

**Architecture:** Three small runtime edits (forward-suppress gate in the processing worker, folded phantom blocklist in the output worker, dead-knob deletion incl. UI rows) plus one new `tools/` calibrator script; each covered by tcltest before the code change.

**Tech Stack:** Tcl/tcltest, existing `pa` + `audio::energy` for mic sampling, `jbr::unix` for file I/O.

**Spec:** `docs/superpowers/specs/2026-12-01-silence-detector-design.md`

## Global Constraints

- No new dependencies; mic access reuses `pa`.
- Audio chunks are 25ms (`audio_chunk_seconds 0.025`); 3-chunk onset is ~75ms. Do not change chunking.
- Style per `AGENTS.md`: minimal code, snake_case, `::namespace::variable`, traces, tcltest for behavior.
- Gates: `cd src/tests && ./run-tests.sh` must report 0 failures; no commit hooks exist (all hooks are samples).
- Percentiles in the calibrator are nearest-rank over chunk sequences.
- Stale deleted config keys in user files are left inert, never purged.

## Review Focus

- Streaming-engine short utterance (`yes` on a `self_endpoint==1` engine) still finalizes and types — pinned in Task 1 by `short-streaming-untouched`.
- Real one-word utterance (`So?`) survives the blocklist — pinned in Task 2 by `word-so-survives`.
- Noisy-room calibration refuses instead of writing a bad threshold — pinned in Task 4 by `overlap-refuses`.
- Stale dead keys in `~/.talkie.conf` load without error — pinned in Task 3 by `stale-keys-inert`.
- A suppressed short segment notifies `display_partial ""` and never `display_final` — pinned in Task 1 by `short-segment-notifies-clear-only`.

---

### Task 1: Forward-suppress short external-endpoint segments

**Files:**
- Modify: `src/engine.tcl` (processing worker `process_audio` finalize branch, ~lines 449-463)
- Test: `src/tests/engine_worker.test` (append)

**Model:** `sonnet` — worker-thread logic with engine-type branching; judgment on reset placement.

**Interfaces:**
- Consumes: `::engine::should_finalize` (`src/finalization.tcl`), `stt::reset`/`stt::final` (`src/stt.tcl`), existing `worker_reset`/`capture_stderr`/`mock_stt` harness in the test file.
- Produces: gate behavior Task 4 does not depend on; no new procs.

- [ ] **Step 1: Write failing tests** in `src/tests/engine_worker.test`:

```tcl
test engine-worker-short-segment-suppressed "short external segment skips final and resets" -setup {
    worker_reset
    set ::processing::worker::stt_handle mock_stt
    set ::processing::worker::transcribing 1
    set ::processing::worker::self_endpoint 0
    set ::processing::worker::config(min_duration) 0.30
} -body {
    set ::audio::test_energy 10.0
    foreach ts {0.0 0.1 0.2 0.3} {
        capture_stderr [list ::processing::worker::process_audio $ts chunk]
    }
    set ::audio::test_energy 0.0
    foreach ts {0.4 0.5} {
        capture_stderr [list ::processing::worker::process_audio $ts chunk]
    }
    set out {}
    foreach call [::thread::calls] {
        if {[string match "*submit_final*" [dict get $call script]]} { lappend out $call }
    }
    list [llength $out] $::mock_reset_calls
} -result {0 1}
```

```tcl
test short-streaming-untouched "self-endpoint short segment is not suppressed" -setup {
    worker_reset
    set ::processing::worker::stt_handle mock_stt
    set ::processing::worker::transcribing 1
    set ::processing::worker::self_endpoint 1
    set ::processing::worker::config(min_duration) 0.30
} -body {
    set ::audio::test_energy 10.0
    foreach ts {0.0 0.1 0.2 0.3} {
        capture_stderr [list ::processing::worker::process_audio $ts chunk]
    }
    set ::audio::test_energy 0.0
    foreach ts {0.4 0.5} {
        capture_stderr [list ::processing::worker::process_audio $ts chunk]
    }
    list $::processing::worker::last_speech_time $::mock_reset_calls
} -result {0.3 0}
```

```tcl
test short-segment-notifies-clear-only "suppressed segment clears display, never display_final" -setup {
    worker_reset
    set ::processing::worker::stt_handle mock_stt
    set ::processing::worker::transcribing 1
    set ::processing::worker::self_endpoint 0
    set ::processing::worker::config(min_duration) 0.30
} -body {
    set ::audio::test_energy 10.0
    foreach ts {0.0 0.1 0.2 0.3} {
        capture_stderr [list ::processing::worker::process_audio $ts chunk]
    }
    set ::audio::test_energy 0.0
    foreach ts {0.4 0.5} {
        capture_stderr [list ::processing::worker::process_audio $ts chunk]
    }
    set scripts [lmap call [::thread::calls] {dict get $call script}]
    list [expr {[lsearch -glob $scripts "*display_final*"] < 0}] \
         [expr {[lsearch -glob $scripts "*partial_text*"] >= 0}]
} -result {1 1}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `/home/john/bin/tclsh src/tests/engine_worker.test`
Expected: FAIL on `engine-worker-short-segment-suppressed` (currently forwards: `submit_final` count 1, resets 0)

- [ ] **Step 3: Implement the gate** in the worker `process_audio` finalize branch of `src/engine.tcl`: when `self_endpoint == 0` and `speech_duration <= config(min_duration)`, call the recognizer reset path, clear segment state (`last_speech_time 0`, buffer, partial), notify display clear, and skip `process_final` entirely.

- [ ] **Step 4: Run tests to verify all pass**

Run: `/home/john/bin/tclsh src/tests/engine_worker.test` then `./run-tests.sh` from `src/tests`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add src/engine.tcl src/tests/engine_worker.test
git commit -m "feat: suppress short external-endpoint segments before decode"
```

### Task 2: Folded phantom blocklist

**Files:**
- Modify: `src/output.tcl` (worker `submit_final` filter, ~lines 60-64)
- Modify: `src/tests/output_filter.test` (extend; harness already exists from uncommitted work — read it first)

**Model:** `haiku` — mechanical: exact fold order and exact phrase list are spelled out below.

**Interfaces:**
- Consumes: existing `filter_reset` harness and `::output::worker::submit_final` signature.
- Produces: nothing other tasks consume.

- [ ] **Step 1: Write failing tests** appended to `src/tests/output_filter.test`:

```tcl
test whisper-thanks-watching-dropped "submit_final drops 'Thanks for watching!'" -setup { filter_reset } -body {
    ::output::worker::submit_final "Thanks for watching!" 100 93.0
    list [llength $::typed] [llength [::thread::calls]]
} -result {0 1}
```

```tcl
test whisper-long-phantom-period-dropped "submit_final drops 'Thank you for watching.'" -setup { filter_reset } -body {
    ::output::worker::submit_final "Thank you for watching." 100 93.0
    list [llength $::typed] [llength [::thread::calls]]
} -result {0 1}
```

```tcl
test word-so-survives "submit_final keeps 'So?'" -setup { filter_reset } -body {
    ::output::worker::submit_final "So?" 100 93.0
    list $::typed
} -result {{{So?}}}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `/home/john/bin/tclsh src/tests/output_filter.test`
Expected: FAIL on the two dropped tests (typed count 1)

- [ ] **Step 3: Implement the fold** in `submit_final`: `set _norm [string trim [string tolower [regsub -all {\s+} [regsub -all {[.?!]+$} [string trim $text] ""] " "]]]` then `if {$_norm in [list "" "the" "hm" "you" "thank you" "thanks for watching" "thank you for watching"]}` drop with `display_partial ""` only, before the confidence check.

- [ ] **Step 4: Run tests to verify all pass**

Run: `/home/john/bin/tclsh src/tests/output_filter.test` then `./run-tests.sh` from `src/tests`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add src/output.tcl src/tests/output_filter.test
git commit -m "feat: folded phantom blocklist in output filter"
```

### Task 3: Delete dead knobs including UI rows

**Files:**
- Modify: `src/config.tcl` (defaults `array set ::config`, ~lines 50-65)
- Modify: `src/ui-layout.tcl` (defaults mirror ~lines 61-63; dialog rows ~lines 186-188)
- Test: `src/tests/config_defaults.test` (append)

**Model:** `haiku` — deletions plus one load-tolerance test, all spelled out.

**Interfaces:**
- Consumes: `config_load`/`config_save` (`src/config.tcl`), existing `XDG_CONFIG_HOME` isolation pattern in the test file.
- Produces: nothing other tasks consume. Stale user-file keys stay inert per spec.

- [ ] **Step 1: Write failing test** in `src/tests/config_defaults.test`:

```tcl
test stale-keys-inert "unknown keys in talkie.conf load without error" -setup {
    set ::env(XDG_CONFIG_HOME) [file join /tmp/opencode talkie-stale-keys-test]
    file mkdir $::env(XDG_CONFIG_HOME)
    set f [file join $::env(XDG_CONFIG_HOME) talkie.conf]
    set ch [open $f w]; puts $ch {{"speech_engine": "sherpa-onnx", "speech_min_multiplier": 0.6, "max_confidence_penalty": 75}}; close $ch
    array unset ::config
} -body {
    config_load
    list $::config(speech_engine) [info exists ::config(speech_min_multiplier)]
} -result {sherpa-onnx 1}
```

and a defaults-absence assertion for the four keys:

```tcl
test dead-knobs-absent "removed knobs have no defaults" -setup {
    array unset ::config
    config_load
} -body {
    list [info exists ::config(speech_min_multiplier)] [info exists ::config(speech_max_multiplier)] [info exists ::config(speech_floor_percentile)] [info exists ::config(max_confidence_penalty)]
} -result {0 0 0 0}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `/home/john/bin/tclsh src/tests/config_defaults.test`
Expected: FAIL on `dead-knobs-absent` (all four currently exist)

- [ ] **Step 3: Delete** the four keys from both `array set ::config` blocks and delete the three dialog rows (`Speech Min Multiplier`, `Speech Max Multiplier`, `Max Confidence Penalty`) from `build_config_spec`. Keep `audio_threshold`, `silence_seconds`, `min_duration`, `lookback_seconds`, `typing_delay_ms` rows. Verify no remaining references: `grep -rn {speech_min_multiplier\|speech_max_multiplier\|speech_floor_percentile\|max_confidence_penalty} src/ tools/` must return only test expectations.

- [ ] **Step 4: Run tests to verify all pass**

Run: `/home/john/bin/tclsh src/tests/config_defaults.test` then `./run-tests.sh` from `src/tests`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add src/config.tcl src/ui-layout.tcl src/tests/config_defaults.test
git commit -m "feat: remove dead threshold knobs and UI rows"
```

### Task 4: Live VAD calibrator tool

**Files:**
- Create: `tools/calibrate-vad.tcl`
- Create: `src/tests/vad_calibration.test`
- Test: `src/tests/vad_calibration.test`

**Model:** `sonnet` — new tool with hardware interaction; math core must be testable without a mic.

**Interfaces:**
- Consumes: `pa::list_devices` + stream open/read (mirror `src/audio.tcl:refresh_devices` device pick and `src/engine.tcl` worker stream open), `audio::energy $bytes int16`, `~/.talkie.conf` JSON shape from `config_save`.
- Produces: `audio_threshold` value in user config. Pure math lives in proc `::calibrate::recommend {noise_levels speech_levels}` returning `dict {threshold <f> trigger_rate <f> capture_rate <f> separable 0|1}` so the test never touches hardware.

- [ ] **Step 1: Write failing test** in `src/tests/vad_calibration.test`:

```tcl
test separated-recommends-between "floor/speech separation yields in-between threshold" -body {
    set r [::calibrate::recommend {1.0 2.0 3.0 2.5 1.5} {40.0 50.0 45.0 60.0 42.0}]
    expr {[dict get $r threshold] > 3.0 && [dict get $r threshold] < 40.0 && [dict get $r separable]}
} -result 1
```

```tcl
test overlap-refuses "overlapping floor/speech refuses" -body {
    set r [::calibrate::recommend {1.0 20.0 40.0 35.0} {5.0 30.0 45.0 50.0}]
    dict get $r separable
} -result 0
```

Proc contract: nearest-rank percentiles over each list; `threshold = max(noise_p99 * 4, noise_max + 3.0)`; `separable = threshold < speech_p10`; `trigger_rate` = fraction of noise levels above threshold; `capture_rate` = fraction of speech levels above threshold. Source the math from the tool file without running hardware: structure the tool so `::calibrate::recommend` is defined at top level before any hardware code, and the test sources the file with a `pa` stub or guards hardware behind `if {$::argv0 eq [info script]}`-style main guard — implementer's choice, test must run under plain `/home/john/bin/tclsh`.

- [ ] **Step 2: Run test to verify it fails**

Run: `/home/john/bin/tclsh src/tests/vad_calibration.test`
Expected: FAIL (`::calibrate::recommend` unknown)

- [ ] **Step 3: Implement `tools/calibrate-vad.tcl`**: the `::calibrate::recommend` proc per contract above, plus main flow — pick preferred input device (same match logic as `refresh_devices`), record 3s room silence as 25ms int16 chunks via `audio::energy`, wait keypress, record fixed 5s prompted read with identical chunking, print noise `p50`/`p99`/`max`, speech `p10`/`p50`, candidate threshold, trigger/capture rates, and on `separable` back up `~/.talkie.conf` to `~/.talkie.conf.bak` and write `audio_threshold`; on refuse, print Silero recommendation and exit 2; no mic names `pa::list_devices` and exits nonzero.

- [ ] **Step 4: Run tests to verify all pass**

Run: `/home/john/bin/tclsh src/tests/vad_calibration.test` then `./run-tests.sh` from `src/tests`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add tools/calibrate-vad.tcl src/tests/vad_calibration.test
git commit -m "feat: live VAD calibrator tool"
```
