# Adaptive Floor Tracker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the fixed energy threshold with a worker-tracked noise floor so the threshold follows the room.

**Architecture:** The processing worker keeps a 400-level ring buffer gated on non-speech judgments; the energy branch of `is_speech` compares against `max(floor_p70 * 4, 5.0)` instead of `config(audio_threshold)`. The config key becomes the seed (`floor = audio_threshold / 4` at init/reset) and manual fallback. No new keys, no UI changes, Silero path untouched.

**Tech Stack:** Tcl/tcltest, existing `engine_worker.test` mock-Thread harness.

**Spec:** `docs/superpowers/specs/2026-12-01-silence-detector-design.md` (Addendum 2026-12-01)

## Global Constraints

- No new dependencies; no new config keys; no UI changes (Calibrate button already writes the seed).
- Audio chunks are 25ms; 3-chunk onset stays hardcoded. Do not change chunking.
- Adaptation constants hardcoded: 400-level buffer (~10s), p70, x4 multiplier, 5.0 clamp, 40-chunk bootstrap.
- Floor buffer appends only non-speech judgments; first 40 chunks after init/reset always append.
- Seed: `floor = audio_threshold / 4` at worker init, `set_transcribing 0`, and `reset`; `update_config audio_threshold` reseeds.
- Style per `AGENTS.md`: minimal code, snake_case, `::namespace::variable`, traces, tcltest.
- Gates: `cd src/tests && ./run-tests.sh` must report 0 failures.

## Review Focus

- Long loud utterance does not drag the floor up and cut its own tail — pinned in Task 1 by `floor-ignores-sustained-speech`.
- Sudden room change re-baselines within the window — pinned in Task 1 by `floor-tracks-rising-room`.
- Silent mic clamps at 5.0 instead of gating everything as speech — pinned in Task 1 by `silent-mic-clamps`.
- Day-one behavior matches the old fixed threshold — pinned in Task 1 by existing energy tests passing via updated `worker_reset` (seed `floor = 5.0 / 4`, effective `max(1.25 * 4, 5.0) = 5.0`).
- Engine/model switch clears stale floor — pinned in Task 1 by `reset-reseeds-floor`.

---

### Task 1: Adaptive floor in the processing worker

**Files:**
- Modify: `src/engine.tcl` (worker `is_speech` energy branch ~line 295; worker `init`, `set_transcribing`, `reset`, `update_config`)
- Test: `src/tests/engine_worker.test` (extend `worker_reset`, append tests)

**Model:** `sonnet` — worker-thread state and judgment interplay; seeding/reset semantics need care.

**Interfaces:**
- Consumes: existing `worker_reset`/`capture_stderr`/`mock_stt` harness, `::processing::worker::config(audio_threshold)`.
- Produces: `floor_levels` (list), `floor` (float) worker vars; effective threshold used only inside `is_speech`.

- [ ] **Step 1: Write the failing tests** in `src/tests/engine_worker.test`:

```tcl
test floor-tracks-rising-room "p70 of recent non-speech sets the floor" -setup {
    worker_reset
} -body {
    foreach e {1.0 2.0 1.5 2.5 3.0} {
        ::processing::worker::note_level $e 0
    }
    set ::processing::worker::floor
} -result 2.5
```

```tcl
test floor-ignores-sustained-speech "speech judgments never enter the buffer" -setup {
    worker_reset
    ::processing::worker::note_level 2.0 0
} -body {
    ::processing::worker::note_level 60.0 1
    list [llength $::processing::worker::floor_levels] $::processing::worker::floor
} -result {1 2.0}
```

```tcl
test silent-mic-clamps "all-zero floor clamps effective threshold at 5.0" -setup {
    worker_reset
} -body {
    ::processing::worker::effective_threshold
} -result 5.0
```

```tcl
test reset-reseeds-floor "set_transcribing 0 clears buffer and reseeds from config" -setup {
    worker_reset
    ::processing::worker::stt_handle mock_stt
    ::processing::worker::transcribing 1
    ::processing::worker::note_level 9.0 0
} -body {
    ::processing::worker::set_transcribing 0
    list [llength $::processing::worker::floor_levels] $::processing::worker::floor
} -result {0 1.25}
```

Helper contract both tests and implementation share: `note_level {level is_speech}` appends when `!is_speech` or fewer than 40 total notes since reset, keeps the last 400, sets `floor` to the nearest-rank p70; `effective_threshold {}` returns `max(floor * 4.0, 5.0)`. Update `worker_reset` to set `floor_levels {}` and `floor 1.25` (seed `5.0 / 4`, effective `5.0`, preserving current expectations).

- [ ] **Step 2: Run test to verify it fails**

Run: `/home/john/bin/tclsh src/tests/engine_worker.test`
Expected: FAIL (`note_level` unknown command)

- [ ] **Step 3: Implement in `src/engine.tcl`**: add `floor_levels`/`floor`/`floor_notes` worker vars; `note_level` and `effective_threshold` procs in `::processing::worker`; init/reset/`set_transcribing 0` seed `floor` from `config(audio_threshold) / 4.0` and clear the buffer; `update_config audio_threshold` reseeds; energy branch computes `audiolevel` via `note_level` then compares against `effective_threshold` instead of `config(audio_threshold)`.

- [ ] **Step 4: Run tests to verify all pass**

Run: `/home/john/bin/tclsh src/tests/engine_worker.test` then `./run-tests.sh` from `src/tests`
Expected: 0 failures (existing energy tests unchanged: seeded effective threshold equals old `audio_threshold`)

- [ ] **Step 5: Commit**

```bash
git add src/engine.tcl src/tests/engine_worker.test
git commit -m "feat: adaptive noise floor for energy VAD"
```
