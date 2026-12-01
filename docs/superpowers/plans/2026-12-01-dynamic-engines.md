# Dynamic Engines Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** UI Settings exposes any engine/model added to registry or `models/` without hardcoded edits.

**Architecture:** Make `::engine::engine_registry` the single source of truth; derive UI list, model scan, and init path from it.

**Tech Stack:** Tcl, tcltest, existing `src/engine.tcl`, `src/config.tcl`, `src/ui-layout.tcl`

**Spec:** User choice "All model dirs dynamic" — new `models/<engine>/<model>` dirs and new registry entries appear in Settings automatically.

## Global Constraints

- Tcl codebase, no new dependencies.
- `src/tests/run-tests.sh` must stay green (77 tests).
- Keep 3 shipped engines working: vosk, sherpa-onnx, whisper-ov.

## Review Focus

- Empty `models/offline-ctc/` dir should not appear as broken model — expect skipped.
- Symlinked vosk model dirs must still list — expect `glob` keeps working.
- Unknown future engine with no special UI still gets generic Model dropdown — expect fallback row.
- `~/.talkie.conf` with old engine name still loads — expect no crash, validation falls back.
- `models/faster-whisper/` single-file layout (no subdir) ignored until backend returns — expect no crash.

---

### Task 1: Registry as source of truth + generic init

**Files:**
- Modify: `src/engine.tcl:16-55,604-648`
- Test: `src/tests/engine_dynamic.test`

**Model:** `sonnet` — multi-file coordination, pattern matching.

**Interfaces:**
- Consumes: existing `engine_registry` array.
- Produces: `::engine::list_engines {} -> list`, `::engine::model_config_key {engine} -> key`, generic `::engine::initialize` branch.

- [ ] **Step 1: Write the failing test**

```tcl
test list-engines-from-registry "list_engines returns sorted registry keys" -body {
  lsort [::engine::list_engines]
} -result {sherpa-onnx vosk whisper-ov}

test generic-model-key "model_config_key maps engine to config key" -body {
  list [::engine::model_config_key vosk] [::engine::model_config_key sherpa-onnx] [::engine::model_config_key whisper-ov] [::engine::model_config_key bogus]
} -result {vosk_modelfile sherpa_modelfile whisperov_modelfile {}}

test dynamic-engine-init-path "new registry entry resolves model dir without code change" -setup {
  set ::config(testeng_modelfile) m1
} -body {
  set ::engine::engine_registry(testeng,model_dir) testeng
  set ::engine::engine_registry(testeng,model_config) testeng_modelfile
  set ::engine::engine_registry(testeng,type) critcl
  list [::engine::get_property testeng model_dir] [::engine::model_config_key testeng]
} -cleanup {
  array unset ::engine::engine_registry testeng,*
} -result {testeng testeng_modelfile}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `tclsh src/tests/engine_dynamic.test`
Expected: FAIL with "invalid command name ::engine::list_engines"

- [ ] **Step 3: Implement `list_engines` + `model_config_key` + generic `initialize` in `src/engine.tcl`**

Replace `if {$engine eq vosk} ... elseif ...` model_path block with 3 lines using `get_property $engine model_dir` + `get_property $engine model_config`.

- [ ] **Step 4: Run test to verify it passes**

Run: `tclsh src/tests/engine_dynamic.test; ./src/tests/run-tests.sh`
Expected: PASS, suite green.

- [ ] **Step 5: Commit**

```bash
git add src/engine.tcl src/tests/engine_dynamic.test
git commit -m "feat: dynamic engine registry with generic init"
```

### Task 2: Dynamic model scan + UI list

**Files:**
- Modify: `src/config.tcl:81-99`, `src/ui-layout.tcl:39,131-187`
- Test: extend `src/tests/engine_dynamic.test`

**Model:** `sonnet` — UI + config coordination.

**Interfaces:**
- Consumes: `::engine::list_engines`, `get_property model_dir`.
- Produces: `config_refresh_models` populates `<sanitized>_model_files` for any registry engine; `::speech_engines` derived.

- [ ] **Step 1: Write the failing test**

```tcl
test refresh-discovers-new-engine "config_refresh_models picks up models/<dir> for new registry engine" -body {
  file mkdir models/testeng; file mkdir models/testeng/m1
  set ::engine::engine_registry(testeng,model_dir) testeng
  set ::engine::engine_registry(testeng,model_config) testeng_modelfile
  config_refresh_models
  set found [info exists ::testeng_model_files]
  file delete -force models/testeng
  array unset ::engine::engine_registry testeng,*
  set found
} -result 1
```

- [ ] **Step 2: Run test to verify it fails**

Run: `tclsh src/tests/engine_dynamic.test`
Expected: FAIL (no testeng_model_files).

- [ ] **Step 3: Implement loop in `config_refresh_models`, derive `::speech_engines` from registry, generic Model row fallback in `build_config_spec`**

Keep per-engine Threads/Device rows; add `else` fallback showing only Model dropdown.

- [ ] **Step 4: Run tests**

Run: `./src/tests/run-tests.sh`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add src/config.tcl src/ui-layout.tcl src/tests/engine_dynamic.test
git commit -m "feat: dynamic model scan and Settings list"
```
