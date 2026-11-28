# Whisper Benchmark Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Benchmark Whisper `small.en`, `large-v3-turbo`, and Distil-`large-v3` in Talkie as-is to decide if CPU latency is acceptable before any NPU work.

**Architecture:** No engine code changes. Reuse `sherpa::detect_kind` (`*whisper*` name marker) + `load_whisper_model` offline batch path; add install helper(s) following `install-parakeet-model.sh`; measure existing `vosk_ms` decode timing per utterance at fixed config.

**Tech Stack:** Tcl, sherpa-onnx critcl offline-whisper recognizer, bash install helpers, `tcltest`.

**Spec:** `MODELS.md` (whisper kind row + latency table), `src/sherpa/sherpa_procs.tcl:30,135-148` (detect + loader), `src/sherpa/sherpa.tcl:470-520` (offline whisper binding), `src/engine.tcl:472-500` (`vosk_ms` timing), prior agreement: fixed config benchmark, defer NPU engine until numbers miss target.

## Global Constraints

- Models live under `models/sherpa-onnx/`; directory name must contain `whisper` for auto-detect.
- Whisper model dir layout: `*encoder*.onnx` + `*decoder*.onnx` + `*tokens.txt` (int8 preferred via `_pick` logic).
- Fixed benchmark config: `sherpa_num_threads 4`, `silence_seconds 0.3`, `partial_stable_seconds 0.6`, `lookback_seconds 0.5`, `vad_engine threshold`.
- No changes to `src/sherpa/sherpa.tcl` bindings, `src/engine.tcl` pipeline, or `src/ov/` NPU path in this plan.
- Qwen3-ASR and any NPU engine are explicitly out of scope.
- Verify with `cd src/tests && tclsh all_tests.tcl`.

## Review Focus

- `large-v3-turbo` decode blocking next-segment start beyond stale-guard 500ms window — expect delayed start, not lost audio; log it.
- Int8 vs fp32 filename surprise changing decode time 2-3x — record exact `.onnx` filenames weighed.
- Long-utterance (>15s) Whisper autoregressive blowup vs 7s clips — note if tested clips are short-only.
- `tokens.txt` glob picking wrong file when multiple present — check `load_whisper_model` picks intended vocab.
- Speech right after slow decode partially dropped by stale-guard — flag any gap in notes.

---

### Task 1: Whisper model install helper

**Files:**
- Create: `tools/install-whisper-bench-models.sh`
- Test: manual run `--help` / dry listing; existing suite untouched

**Model:** `haiku` — mechanical: 1 file following an existing 13-line script pattern.

**Interfaces:**
- Consumes: `tools/install-parakeet-model.sh:1-13` (DEST/URL/curl/tar pattern), `https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models` tarball names.
- Produces: executable script installing 3 dirs into `models/sherpa-onnx/` for Task 2.

- [ ] **Step 1: Write the install script following the parakeet pattern**

Create `tools/install-whisper-bench-models.sh` (executable, `set -euo pipefail`, `DEST=models/sherpa-onnx`) downloading and extracting exactly:
  - `sherpa-onnx-whisper-small.en.tar.bz2`
  - `sherpa-onnx-whisper-large-v3-turbo.tar.bz2` (int8 variant if release names it `...-int8.tar.bz2` — verify against release listing and use exact filename)
  - Distil-Whisper `large-v3` sherpa-onnx tarball if present under asr-models tag; if absent, script prints `SKIP: no sherpa-onnx distil-large-v3 tarball` and continues with the other two (do not hand-convert HF weights in this task).
Each entry: `curl -sSL $URL -o tmp.tar.bz2 && tar -xjf tmp.tar.bz2 && rm -f tmp.tar.bz2`. Resolve final URLs with `curl -sSL https://github.com/k2-fsa/sherpa-onnx/releases/expanded_assets/asr-models | grep -o 'sherpa-onnx-whisper-[^"]*\.tar\.bz2'` before hardcoding.

- [ ] **Step 2: Verify script syntax and dir layout contract**

Run: `bash -n tools/install-whisper-bench-models.sh && chmod +x tools/install-whisper-bench-models.sh && echo OK`
Expected: `OK`, no syntax errors.

- [ ] **Step 3: Verify one model dir matches loader glob (after download)**

Run: `ls models/sherpa-onnx/sherpa-onnx-whisper-small.en/ | grep -E 'encoder|decoder|tokens'`
Expected: at least one `*encoder*.onnx`, one `*decoder*.onnx`, one `*tokens.txt` listed.

- [ ] **Step 4: Commit**

```bash
git add tools/install-whisper-bench-models.sh
git commit -m "feat: add whisper benchmark model installer"
```

### Task 2: Fixed-config CPU benchmark + log

**Files:**
- Create: `docs/whisper-bench-2026-11-28.md` (results table)
- Modify: none (config set via GUI or `~/.talkie.conf` at bench time, not committed)
- Test: `src/tests/all_tests.tcl` still passes; results file exists

**Model:** `sonnet` — judgment: run app, drive real mic/file utterances, interpret `vosk_ms` timing.

**Interfaces:**
- Consumes: Task 1 model dirs; `src/engine.tcl:472-500` timing (`vosk_ms` on stderr + `display_final`); `MODELS.md:32-40` baseline rows.
- Produces: `docs/whisper-bench-2026-11-28.md` table consumed by Task 3 decision.

- [ ] **Step 1: Confirm suite green before benchmarking**

Run: `cd src/tests && tclsh all_tests.tcl`
Expected: all tests pass (or only pre-existing skips).

- [ ] **Step 2: Run benchmark at fixed config and record**

Set `~/.talkie.conf`: `sherpa_num_threads 4`, `silence_seconds 0.3`, `partial_stable_seconds 0.6`, `lookback_seconds 0.5`, `vad_engine threshold`. For each model (`moonshine-tiny-en-int8` baseline, `whisper-tiny.en` baseline, `whisper-small.en`, `whisper-large-v3-turbo`, distil if installed): select in Settings, speak/read same ~7s English clip 3x, capture `SEGMENT-END` + decode-ms lines from stderr. Write `docs/whisper-bench-2026-11-28.md` with columns: `model | onnx files (int8?) | trial decode ms (3x) | median | RTF (=median/7000) | notes (dropped next-segment? wrong tokens file?)`.

- [ ] **Step 3: Verify results file complete**

Run: `grep -c 'whisper' docs/whisper-bench-2026-11-28.md && cd src/tests && tclsh all_tests.tcl 2>&1 | tail -3`
Expected: grep count >= 3 rows; suite still passes.

- [ ] **Step 4: Commit**

```bash
git add docs/whisper-bench-2026-11-28.md
git commit -m "bench: whisper small/large-turbo/distil decode latency at fixed config"
```

### Task 3: Decision — adopt, default, or defer to NPU

**Files:**
- Modify: `MODELS.md:32-40` (only if numbers warrant)
- Test: `cd src/tests && tclsh all_tests.tcl`

**Model:** `sonnet` — judgment: threshold call from Task 2 numbers.

**Interfaces:**
- Consumes: `docs/whisper-bench-2026-11-28.md` table from Task 2.
- Produces: updated `MODELS.md` recommendation row or explicit `deferred` note; no code change.

- [ ] **Step 1: Apply decision rule and edit `MODELS.md` or record deferral**

Rule: median decode <= 600ms on ~7s clip → add row to recommended table with measured latency; 600ms-1500ms → list as `high-accuracy opt-in`; > 1500ms or consistent next-segment drops → leave table unchanged and append 3-line `NPU follow-up` note to `docs/whisper-bench-2026-11-28.md` (which engine: OpenVINO GenAI vs ORT OpenVINO-EP). One edit only, no binding/pipeline changes.

- [ ] **Step 2: Run suite to confirm docs-only change**

Run: `cd src/tests && tclsh all_tests.tcl 2>&1 | tail -3`
Expected: PASS.

- [ ] **Step 3: Commit**

```bash
git add MODELS.md docs/whisper-bench-2026-11-28.md
git commit -m "docs: whisper benchmark decision"
```
