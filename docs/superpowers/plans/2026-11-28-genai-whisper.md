# GenAI Whisper Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a working `whisper-ov` engine (OpenVINO GenAI WhisperPipeline, CPU) selectable in Talkie Settings.

**Architecture:** New critcl package `src/genai/genai.tcl` (dlopen-based, no headers) exposing the offline batch shape (`process` buffers + resamples, `final-result` decodes); `stt::create` dispatches to it; registry/config/UI wiring follows the sherpa-onnx pattern exactly.

**Tech Stack:** Tcl 9, critcl 3.1, OpenVINO GenAI C API 2026.4 (runtime-loaded), existing `stt::`/`engine.tcl` contracts.

**Spec:** `docs/superpowers/specs/2026-11-28-genai-whisper-design.md`

## Global Constraints

- `process` returns `{partial {} endpoint 0}` always; `final` returns `{text T confidence 100}` (confidence always 100, no filter).
- Registry entry: `whisper-ov,type critcl`, `model_dir whisper-ov`, `model_config whisperov_modelfile`, `endpointing external`, `emits_partials no`.
- Config keys: `whisperov_modelfile` default `whisper-large-v3-turbo-int8-ov`, `whisperov_device` default `CPU`, `whisperov_lib` default empty (auto-glob); `config_model_change` trace like `sherpa_modelfile`.
- GenAI consumes 16 kHz float mono in [-1,1]; resample in C before buffering.
- Only these 10 C functions, signatures in spec appendix: `pipeline_create/generate/free`, `decoded_results_get_text_at/free`, `whisper_generation_config_create/set_language/set_task`, `pipeline_set_generation_config`, `generation_config_free`.
- Model lives at `models/whisper-ov/whisper-large-v3-turbo-int8-ov` (moved from `~/pkg/models/whisper-large-v3-turbo-int8-ov`; `models/` is gitignored).
- Verify with `cd src/tests && tclsh all_tests.tcl`.
- No NPU work, no Python at runtime, no changes to VAD/finalization/output workers.

## Review Focus

- 44.1 kHz device audio resampled wrong → garbage transcript; feed 44100 Hz wav in contract test, assert phrase (Task 2).
- Empty buffer finalized → must return `{text {}}` without calling generate (Task 1).
- Partial model dir (missing `.bin`) → `create` throws naming the path (Task 1).
- Wrong genai lib path → `create` throws naming path+symbol (Task 1).
- 26 s utterance through chunking → assert tail phrase `SampleFiles.com` (Task 2).

---

### Task 1: genai critcl binding

**Files:**
- Create: `src/genai/genai.tcl`, `src/genai/Makefile` (mirror `src/sherpa/Makefile`: `CRITCL = /home/john/bin/critcl`, `all: $(CRITCL) -pkg genai.tcl`, `clean: rm -rf lib`)
- Test: `src/tests/genai_whisper_unit.test` (no model needed: error paths + buffer logic via create-failure cases and a mock? No — unit test uses `genai::detect_whisper_dir` on fixture dirs + create-failure assertions; decode covered in Task 2)

**Model:** `sonnet` — C + Tcl integration from prose, critcl dlopen/dlsym pattern.

**Interfaces:**
- Consumes: spec appendix C signatures; `src/sherpa/sherpa.tcl:203-258` (offline ctx shape: process buffers / final-result decodes / reset / close).
- Produces: `genai::detect_whisper_dir dir→bool`, `genai::resolve_lib ?path?→path`, `genai::create_whisper -path -rate -device -lib -language -task → handle`, handle subcommands `process chunk→{partial {} endpoint 0}`, `final-result→{text T}`, `reset→ok`, `close→ok`.

- [ ] **Step 1: Write the failing test `src/tests/genai_whisper_unit.test`**

```tcl
test detect-missing "detect_whisper_dir 0 without encoder xml" -body {
    genai::detect_whisper_dir /tmp/opencode/no-model-here
} -result 0
test create-missing-model "create throws naming the dir" -body {
    genai::create_whisper -path /tmp/opencode/no-model-here -rate 44100
} -returnCodes error -match glob -result {*no-model-here*}
test create-bad-lib "create throws naming the lib path" -body {
    genai::create_whisper -path /tmp/opencode/no-model-here -rate 44100 -lib /tmp/opencode/no-lib.so
} -returnCodes error -match glob -result {*no-lib.so*}
```
Setup: build first with `cd src/genai && make`; `lappend auto_path [file join $::testdir .. genai lib]` (mirrors `stt_contract.test`); assert `package require genai` succeeds.

- [ ] **Step 2: Run test to verify it fails**

Run: `cd src/tests && tclsh genai_whisper_unit.test 2>&1 | tail -5`
Expected: FAIL / error — `can't find package genai`.

- [ ] **Step 3: Implement `src/genai/genai.tcl`**

critcl package `genai 1.0`, `package require critcl 3.1`, link only `-ldl`. C: `dlopen` core lib from `<genai_dir>/../openvino/libs/libopenvino.so.2641` (`RTLD_NOW|RTLD_GLOBAL`) then genai lib absolute path, `dlsym` the 10 functions (fail naming symbol). Context struct: `ov_genai_whisper_pipeline*`, float `buf/len/cap`, `int rate`, closed flag; delete handler frees pipeline + buffer. Object command `GenaiRecObjCmd` with `process` (int16→float /32768, linear resample `rate`→16000, append; returns `{partial {} endpoint 0}`), `final-result` (empty buffer → `{text {}}`; else generate with NULL config, `get_text_at` two-call, clear buffer, `{text T}`), `reset`, `close`. Tcl: `genai::detect_whisper_dir` (true iff `openvino_encoder_model.xml` exists), `genai::resolve_lib` (explicit path or glob `~/pkg/ov-genai-venv/lib/python*/site-packages/openvino_genai/libopenvino_genai.so.*`), `genai::create_whisper` (validates dir + files `openvino_encoder_model.xml`, `openvino_decoder_model.xml`; `pipeline_create(dir, device, 0)`; genconfig create→`set_language("en")`→`set_task("transcribe")`→`pipeline_set`→free config).

- [ ] **Step 4: Run test to verify it passes**

Run: `cd src/tests && tclsh genai_whisper_unit.test 2>&1 | tail -3`
Expected: all pass (compile may take ~1 min first time).

- [ ] **Step 5: Commit**

```bash
git add src/genai/genai.tcl src/genai/Makefile src/tests/genai_whisper_unit.test
git commit -m "feat: genai whisper critcl binding with dlopen"
```

### Task 2: Model placement + contract test

**Files:**
- Move: `~/pkg/models/whisper-large-v3-turbo-int8-ov` → `models/whisper-ov/whisper-large-v3-turbo-int8-ov` (`mv`, gitignored, no commit)
- Create: `src/tests/genai_whisper_contract.test`

**Model:** `sonnet` — judgment: binary audio handling, decode verification, resample correctness.

**Interfaces:**
- Consumes: Task 1 `genai::create_whisper` + handle subcommands; `test_audio/voice-sample.wav` (26.3 s, 44100 Hz mono int16).
- Produces: passing contract test proving end-to-end decode through the binding.

- [ ] **Step 1: Move model + write the failing contract test**

Run: `mkdir -p models/whisper-ov && mv ~/pkg/models/whisper-large-v3-turbo-int8-ov models/whisper-ov/ && ls models/whisper-ov/whisper-large-v3-turbo-int8-ov | grep -E 'encoder|decoder|tokenizer'`
Expected: `openvino_encoder_model.xml`, `openvino_decoder_model.xml`, tokenizer files listed.

```tcl
test whisper-decode "26s 44.1k wav decodes with resample" -body {
    set h [genai::create_whisper -path [file normalize [file join $::testdir .. .. models whisper-ov whisper-large-v3-turbo-int8-ov]] -rate 44100]
    # feed wav data skipping 44-byte header, in 0.5s chunks, like engine.tcl process_audio
    set d [read_wav_data ...]; # helper in test file: parse RIFF, return raw bytes + rate
    $h process $chunk ... ; set r [$h final-result]; $h close; dict get $r text
} -match glob -result {*sample voice recording*}
test whisper-tail "chunked long-form keeps the tail" -body { ...same... } -match glob -result {*SampleFiles.com*}
test whisper-empty "empty buffer final is empty" -body {
    set h [genai::create_whisper -path $modeldir -rate 44100]; set r [$h final-result]; $h close; dict get $r text
} -result {}
```
Gate with `testConstraint whisperReady [file isdirectory $modeldir]` so it SKIPS (not fails) without the model, mirroring `stt_contract.test`.

- [ ] **Step 2: Run test to verify decode works**

Run: `cd src/tests && tclsh genai_whisper_contract.test 2>&1 | tail -5`
Expected: PASS (decode ~8 s CPU first run) or SKIP without model.

- [ ] **Step 3: Commit**

```bash
git add src/tests/genai_whisper_contract.test
git commit -m "test: genai whisper contract test with resample"
```

### Task 3: Engine/config/UI wiring

**Files:**
- Modify: `src/stt.tcl` (create branch), `src/engine.tcl:18-32,619-634` (registry + model-path branch), `src/config.tcl:40-70,96-98` (3 defaults + trace), `src/ui-layout.tcl:39` (engines list)

**Model:** `sonnet` — 4-file coordination following the sherpa pattern verbatim.

**Interfaces:**
- Consumes: Task 1 binding (`package require genai` via auto_path `src/genai/lib`); Task 2 model dir.
- Produces: `"whisper-ov"` selectable in Settings, hot-swappable, engine init resolves `models/whisper-ov/<whisperov_modelfile>`.

- [ ] **Step 1: Wire `stt::create` + registry + config + UI**

In `src/stt.tcl` `::stt::create`, add branch (mirroring sherpa-onnx, forwarding `whisperov_device`/`whisperov_lib` from cfg like `sherpa_num_threads`):
```tcl
whisper-ov {
    package require genai
    set opts [list -rate $rate -device CPU -language en -task transcribe]
    foreach {key flag} {whisperov_device -device whisperov_lib -lib} {
        if {[dict exists $cfg $key] && [dict get $cfg $key] ne ""} {lappend opts $flag [dict get $cfg $key]}
    }
    return [genai::create_whisper -path $model_path {*}$opts]
}
```
In `src/engine.tcl` registry add 5 lines mirroring sherpa-onnx with `whisper-ov,command ""`, `type critcl`, `model_dir whisper-ov`, `model_config whisperov_modelfile`, `endpointing external`, `emits_partials no`; add `elseif {$engine_name eq "whisper-ov"}` model-path branch mirroring lines 625-630 using `$::config(whisperov_modelfile)`. In `src/config.tcl` add 3 defaults (`whisperov_modelfile whisper-large-v3-turbo-int8-ov`, `whisperov_device CPU`, `whisperov_lib {}`) + `trace add variable ::config(whisperov_modelfile) write config_model_change`. In `src/ui-layout.tcl:39` extend list to `{vosk sherpa-onnx whisper-ov}`. Processing-worker `init` auto_path: add `[file join $script_dir genai lib genai]` next to the vosk/sherpa lines (`engine.tcl:180-184`).

- [ ] **Step 2: Run full suite + smoke-select the engine**

Run: `cd src/tests && tclsh all_tests.tcl 2>&1 | tail -3`
Expected: all pass including the 2 new test files.
Smoke (headless, no GUI): `echo 'lappend auto_path src/genai/lib; package require genai; puts [genai::detect_whisper_dir models/whisper-ov/whisper-large-v3-turbo-int8-ov]' | tclsh` from repo root → `1`.

- [ ] **Step 3: Commit**

```bash
git add src/stt.tcl src/engine.tcl src/config.tcl src/ui-layout.tcl
git commit -m "feat: wire whisper-ov engine into registry, config, UI"
```
