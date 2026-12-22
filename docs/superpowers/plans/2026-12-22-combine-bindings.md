# Combine Bindings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the duplicated C in Talkie's speech bindings with one shared layer, and run Whisper and Silero on one OpenVINO version.

**Architecture:** `src/common/recognizer.h` defines a C++ base class plus the Tcl command that drives it. `ov` (absorbing `genai`), `sherpa` and `vosk` each supply small subclasses. `stt.tcl` then passes results straight through.

**Tech Stack:** Tcl 9.1, critcl 3.1, C++17, OpenVINO 2026.4.1 + GenAI, sherpa-onnx C API, libvosk.

**Spec:** `docs/superpowers/specs/2026-12-22-combine-bindings-design.md`

## Global Constraints

- Work in the worktree on branch `combine-bindings`, never in `/home/john/src/talkie` itself: the user runs Talkie from there.
- Do not launch `talkie.tcl` or `talkie.sh`. Port 47823 is single-instance and would reach the user's running app.
- Do not read or write `~/.config/talkie.conf`, `~/.talkie` or `~/.talkie.log`.
- Use `/home/john/bin/tclsh` and `/home/john/bin/critcl`. Link `-L/home/john/pkg/install/lib -ltclstub`.
- Never use `critcl::cproc` with a `Tcl_Obj*` return type (crashes on Tcl 9).
- All three packages compile with `-x c++ -std=c++17`.
- No C++ exception may leave a binding; it becomes a Tcl error.
- `lib/`, `include/`, `bin/` and `models` are gitignored. `models/` in the worktree is a symlink to the main checkout: never write to it.
- Leave the `/home/john` build paths, default engines and default devices as they are.
- Comments: default to none, one or two lines at most, saying why.
- Commit messages end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`.
- Baseline: main suite 189 passed, 0 skipped, 0 failed; sherpa suite 17 passed.

Test commands, from the worktree root:

| Name | Command |
|---|---|
| main suite (~45 s) | `src/tests/run-tests.sh` |
| sherpa suite | `/home/john/bin/tclsh src/sherpa/tests/sherpa.test` |
| vosk suite | `/home/john/bin/tclsh src/vosk/tests/vosk.test` |
| ov script | `/home/john/bin/tclsh src/ov/test_ov.tcl` |

The CPU-only suites may run at the same time as each other. Only one command may use the NPU at a time, and the main suite uses it.

## Review Focus

- `final-result` with no audio fed → empty text, confidence 100, no error (Tasks 1, 2, 3)
- an option given without its value → error naming the option, not "unknown option" (Task 1)
- a decode that throws → Tcl error, and the same handle works on the next utterance (Task 1)
- repeated engine swaps → `close` frees the model, so Vosk memory does not grow (Task 3)
- transcripts longer than the old 4,096/16,384-byte buffers, or with non-ASCII text → returned whole (Tasks 2, 3)

---

### Task 1: Shared layer and the merged `ov` package

**Files:**
- Create: `src/common/recognizer.h`, `src/ov/ov_procs.tcl`, `src/tests/ov_shared.test`
- Modify: `src/ov/ov.tcl`, `src/ov/Makefile`, `src/ov/test_ov.tcl`, `src/Makefile`, `src/stt.tcl:35-55`, `src/engine.tcl:208-212`, `src/talkie.sh:9`, `src/tests/run-tests.sh:20`, `src/test_vad_silero.tcl`, `tools/precompile-whisper.tcl`, `tools/test-whisper-npu-isolated.sh`
- Modify (`genai::` → `ov::`, `genai lib` → `ov lib`): `src/tests/genai_npu_guard.test`, `genai_whisper_contract.test`, `genai_whisper_unit.test`, `stt_whisperov_npu_guard.test`; rename the first three to `whisper_*.test`
- Delete: `src/genai/`

**Model:** `opus` — C-to-C++ port, exception safety and library linking.

**Interfaces:**
- Produces, in `src/common/recognizer.h`:

```cpp
class Recognizer {
public:
    virtual ~Recognizer() {}
    virtual void process(const short *pcm, int n, std::string &partial, bool &endpoint) = 0;
    virtual void finish(std::string &text, double &confidence) = 0;  // confidence arrives as 100
    virtual void reset() = 0;
};

// Buffers an utterance as float [-1,1], resampled linearly from in_rate to
// out_rate when they differ; finish() decodes once and clears the buffer,
// including when decode() throws.
class BatchRecognizer : public Recognizer {
public:
    BatchRecognizer(int in_rate, int out_rate);
protected:
    virtual void decode(const std::vector<float> &audio, std::string &text) = 0;
};

enum OptType { OPT_STRING, OPT_INT, OPT_DOUBLE };
struct Option { const char *name; OptType type; void *dest; };  // dest: std::string*, int*, double*
// Parses "-name value" pairs from objv[first]. OPT_INT accepts "44100.0" and truncates.
static int parse_options(Tcl_Interp *, int objc, Tcl_Obj *const objv[], int first,
                         const Option *opts, int count);

// Creates command "<prefix><n>" owning rec and leaves its name in the result.
static int recognizer_command(Tcl_Interp *, const char *prefix, Recognizer *rec);
```

- Produces, in Tcl: `ov::create_whisper ?-path -rate -device -language -task -cache_dir?`, `ov::create_whisper_recognizer`, `ov::detect_whisper_dir dir`. Same options and defaults as their `genai::` versions.
- Handle results: `process` → `partial <s> endpoint <0|1>`; `final-result` → `text <s> confidence <n>`; `reset`, `close` → `ok`.

- [ ] **Step 1: Write `src/tests/ov_shared.test`**, using `whisper-base.en-int8-ov` and the first 7 s of `test_audio/voice-sample.wav` (44100 Hz, 44-byte header). Skip by constraint when the model is absent. Tests:
  - `ov-loads-without-ld-path`: a child `tclsh` run with `env -u LD_LIBRARY_PATH` requires `ov`, and `[dict get [ov::version] build]` matches `2026.4.1*`
  - `whisper-dict-keys`: `[dict keys [$h process $pcm]]` is `{partial endpoint}`; `[dict keys [$h final-result]]` is `{text confidence}`; confidence is 100
  - `whisper-empty-final`: a new handle's `final-result` is `{text {} confidence 100}`
  - `whisper-short-process`: `$h process ""` and `$h process "\x01"` both return `{partial {} endpoint 0}`
  - `whisper-close-deletes`: after `$h close`, `[info commands $h]` is empty
  - `whisper-reset-clears`: process speech, `reset`, `final-result` → empty text
  - `unknown-subcommand`: `$h bogus` → error matching `*bogus*`
  - `option-without-value`: `ov::create_whisper_recognizer -path` → error `missing value for -path`
  - `unknown-option`: `ov::create_whisper_recognizer -nope 1` → error `unknown option -nope`
  - `decode-error-keeps-handle`: a multilingual model (`whisper-large-v3-turbo-int8-ov` is too slow; use an `.en` model through `create_whisper_recognizer` with `-language "<|en|>"`, which aborts generate) errors on `final-result`, and the next `final-result` returns empty text rather than decoding the old audio again
  - `silero-and-whisper-together`: with `vad_silero.tcl` at 44100 Hz, count chunks of 2204 bytes with probability above 0.5 over the 7 s clip: 217 before creating Whisper and 217 after a Whisper decode, and the decode contains `sample voice recording`
- [ ] **Step 2: Run it.** `/home/john/bin/tclsh src/tests/ov_shared.test` → fails, because `ov` has no `create_whisper` and needs `LD_LIBRARY_PATH`.
- [ ] **Step 3: Write `recognizer.h`** with the interface above. The command wrapper catches `std::exception` and `...` around every virtual call.
- [ ] **Step 4: Port `ov.tcl`** to C++17 on OpenVINO 2026.4: take the include, link and `DT_RPATH` settings from `src/genai/genai.tcl:10-22`, add `-l:libopenvino_c.so.2641`, remove `get_best_token`, and add a `WhisperRecognizer : BatchRecognizer(rate, 16000)`. Keep the `.en` rule: an empty language or task is omitted from `generate`. Move `genai_procs.tcl` to `ov_procs.tcl`, renamed to `ov::`, and bundle it with `critcl::tsources`.
- [ ] **Step 5: Switch every caller** in the Files list, then `git rm -r src/genai`. In `talkie.sh` and `run-tests.sh` drop only the `openvino-src` entry; the NPU driver entry stays. In `src/ov/Makefile` drop `OV_LIB`. In `src/Makefile` add `$(MAKE) -C sherpa` to `build` and `clean`.
- [ ] **Step 6: Fix the two stale test scripts.** `test_ov.tcl`: drop the `get_best_token` case and run the model cases on `models/vad/silero_vad_ifless.onnx` (inputs: 0 = f32 `{1 512}`, 2 = f32 `{2 1 128}`). `test_vad_silero.tcl` "state updated": rename to "state frozen during silence" and expect `same` = 1.
- [ ] **Step 7: Build and verify.** `make -C src/ov && make -C src build`, then `ov_shared.test`, `test_ov.tcl`, `src/test_vad_silero.tcl` (13 passed, 0 failed) and the main suite (0 failed, 0 skipped). `git grep -n genai -- src tools ':!*.md'` lists only OpenVINO GenAI library, header and venv references.
- [ ] **Step 8: Commit** `refactor: one ov package for Whisper and Silero on OpenVINO 2026.4`

### Task 2: Sherpa on the shared layer

**Files:**
- Modify: `src/sherpa/sherpa.tcl`, `src/sherpa/sherpa_procs.tcl`, `src/sherpa/Makefile`, `src/sherpa/tests/sherpa.test`
- Delete: `src/sherpa-onnx/`

**Model:** `opus` — struct-offset table and six model kinds that must not regress.

**Interfaces:**
- Consumes: Task 1's `recognizer.h`.
- Produces: `sherpa::create_offline -rate <hz> -config {field value ...}`. Unchanged: `sherpa::version`, `detect_kind`, `is_self_endpoint`, `load_auto`, `load_model`, `create_recognizer`. `load_auto` still accepts `-path -rate -num-threads -provider`.

- [ ] **Step 1: Record current transcripts.** Before changing code, run each installed sherpa model on its test wav through `sherpa::load_auto` at 4 threads and save the text to the scratchpad. The rewritten binding must return identical text for all of them.
- [ ] **Step 2: Add tests to `sherpa.test`:**
  - `final-dict-keys` (streaming and offline CTC): keys `{text confidence}`, confidence 100
  - `empty-final`: `{text {} confidence 100}` for both kinds
  - `short-process`: `""` and one byte return the keys `{partial endpoint}` for both kinds
  - `close-deletes`: `info commands` is empty after `close`
  - `unknown-field`: `sherpa::create_offline -rate 16000 -config {model_config.bogus x}` → error matching `*model_config.bogus*`
  - `corrupt-offline` and `corrupt-streaming`: a temp dir with a valid-looking `tokens.txt` (`a 0`) and `garbage` in `model.int8.onnx`, or in `encoder-chunk.int8.onnx`, `decoder-chunk.int8.onnx` and `joiner-chunk.int8.onnx`. Run each in a child `tclsh`; it prints a caught error and exits 0
  - `long-transcript`: `offline-ctc` fed a test wav repeated until the text passes 16,384 bytes would be slow, so assert instead that `git grep -n "char .*buf\[" src/sherpa/sherpa.tcl` finds no fixed text buffer
- [ ] **Step 3: Run the sherpa suite.** The new tests fail; the original 17 pass.
- [ ] **Step 4: Rewrite the C++.** An online recognizer class and one `BatchRecognizer(rate, rate)` subclass (sherpa resamples internally). `create_offline` starts from the spec's defaults, then applies `-config` through a table of `{name, offsetof(SherpaOnnxOfflineRecognizerConfig, ...), string|int}`. Field names are the struct paths, such as `model_config.nemo_ctc.model`. Keep the strings alive until the create call returns. A NULL recognizer is an error.
- [ ] **Step 5: Replace the six offline loaders** with one Tcl table keyed by kind, giving for each field the ordered glob patterns that `sherpa_procs.tcl` uses today. A missing file is an error naming the role and the directory. Note that `encode*`, `cached_decode*` and `uncached_decode*` (Moonshine) must keep matching distinct files.
- [ ] **Step 6: Delete `src/sherpa-onnx/`.** It holds only tracked files plus built `lib/`. Drop `LD_LIBRARY_PATH` from the Makefile's `test` target if the suite passes without it.
- [ ] **Step 7: Verify.** Sherpa suite: 0 failed, 0 skipped. Transcripts identical to Step 1. Main suite: 0 failed, 0 skipped.
- [ ] **Step 8: Commit** `refactor: sherpa binding on the shared recognizer layer`

### Task 3: Vosk on the shared layer

**Files:**
- Modify: `src/vosk/vosk.tcl`, `src/stt.tcl:17-22`, `src/tests/stt_contract.test`
- Create: `src/vosk/tests/vosk.test`
- Delete: the nine `src/vosk/tests/test_*.tcl` scripts, `src/vosk/tests/README.md`, `src/vosk/speech_transcription_example.tcl`, `src/tests/mocks/vosk.tcl` and its `pkgIndex.tcl` line

**Model:** `opus` — changes utterance behavior and model ownership.

**Interfaces:**
- Consumes: Task 1's `recognizer.h`.
- Produces: `vosk::create -path <dir> -rate <hz>` → handle that owns its model. `vosk::parse_result <json>` → dict `partial <s> text <s> confidence <n>`, the same parser the recognizer uses, exposed for tests. `vosk::load_model` and `vosk::set_log_level` are removed; package init still sets log level -1.

- [ ] **Step 1: Write `vosk.test`** with model `models/vosk/vosk-model-en-us-0.22-lgraph` and the 7 s, 44100 Hz clip from Task 1, fed in 2204-byte chunks:
  - `parse-alternatives`: `{"alternatives" : [{"confidence" : 0.87, "text" : "hello there"}]}` → text `hello there`, confidence 87.0
  - `parse-large-confidence`: `"confidence" : 925.433899` → 925.433899
  - `parse-plain-text`: `{"text" : "just text"}` → confidence 100
  - `parse-partial`: `{"partial" : "hel"}` → partial `hel`
  - `parse-escapes`: `"a \"b\" \\ \u00e9"` in a text value → `a "b" \ é`
  - `parse-raw-utf8`: `{"text" : "café"}` → `café`
  - `transcribe`: final text contains `sample voice recording`
  - `internal-endpoint-kept`: the clip followed by 3 s of zeros; the final text contains `sample voice recording`, and once Vosk has ended the utterance `process` partials still contain it
  - `reset-clears`: the same feed, then `reset`; `final-result` text does not contain `sample`
  - `empty-final`: no error, and the dict keys are `{text confidence}`
  - `short-process`, `close-deletes`: as in Task 2
  - `bad-model-dir`: error naming the path
  - `close-frees-model`: `VmRSS` after the third create/close cycle is within 100 MB of the value after the first
- [ ] **Step 2: Run it.** Fails: `vosk::create` does not exist.
- [ ] **Step 3: Rewrite `vosk.tcl`.** Set max alternatives to 1, as `stt.tcl` does today. When `vosk_recognizer_accept_waveform` returns nonzero, append the final result's text to the kept text and raise the kept confidence to the larger value. Partials and the final are the kept text and the new text joined with one space. The parser takes the first occurrence of each key and scales confidence values up to 1.0 by 100.
- [ ] **Step 4: Update `stt.tcl`'s vosk branch** to `vosk::create -path $model_path -rate $rate`. Remove the two `final-confidence-*` tests from `stt_contract.test`; Step 1 covers them. Delete the files listed above.
- [ ] **Step 5: Verify.** `make -C src/vosk`, vosk suite 0 failed, main suite 0 failed and 0 skipped.
- [ ] **Step 6: Commit** `refactor: vosk binding on the shared recognizer layer`

### Task 4: Application cleanup and documents

**Files:**
- Modify: `src/stt.tcl`, `src/talkie.tcl:94-117`, `src/config.tcl:53,55,65`, `src/ui-layout.tcl:62-63,162-163`, `src/tests/config_defaults.test`, `src/tests/engine_worker.test`, `README.md`, `CLAUDE.md`, `MODELS.md`, `docs/VOSK_PARAMETERS.md`, `tools/NPU-BUILD-GUIDE.md`
- Delete: `src/vosk.tcl`

**Model:** `sonnet` — small edits across several files, plus documents.

**Interfaces:**
- Consumes: all three packages return the common dicts.
- Produces: `stt::process` and `stt::final` return the handle's result unchanged. `stt::create`, `reset` and `destroy` keep their signatures.

- [ ] **Step 1: Write the tests.**
  - `config_defaults.test`, `removed-keys`: after `config_load`, `vosk_beam`, `vosk_lattice` and `sherpa_max_active_paths` are not in `::config`; a temp config file (through `XDG_CONFIG_HOME`) that sets all three loads without error and its `silence_seconds` is applied
  - `engine_worker.test`, `whisper-without-other-engines`: `::processing::worker::init` for `whisper-ov`, given a temp script dir that symlinks everything in `src/` except `vosk` and `sherpa`, returns status `ok`
  - `engine_worker.test`, `startup-loads-no-engine`: `talkie.tcl` contains no `package require vosk`, `sherpa` or `ov`
- [ ] **Step 2: Run both files.** `removed-keys` and `startup-loads-no-engine` fail.
- [ ] **Step 3: Make the edits.** Remove `_normalize_partial` and the JSON handling from `stt.tcl`, including its `package require json`. Remove the Vosk block and `src/vosk.tcl` from `talkie.tcl`, and the `models_dir`, `base_model_dir` and `custom_model_dir` variables if `git grep` shows no other user. Remove the two sliders and the three config defaults.
- [ ] **Step 4: Update the documents** to match: package list, engine contract, build steps, one OpenVINO version from `~/pkg/ov-genai-venv`, `make build` building every package, no `src/genai`, no beam settings. In `NPU-BUILD-GUIDE.md`, say Talkie no longer uses `~/pkg/openvino-src`, and leave the build instructions in place.
- [ ] **Step 5: Verify from clean.** `make -C src clean && make -C src build`, then all four test commands: 0 failed. The main suite has 0 skipped.
- [ ] **Step 6: Commit** `refactor: load engines on demand, drop unused settings`

After the final whole-branch review passes, delete this plan and the spec in the last commit. The package layout and the recognizer contract move into `README.md`'s Architecture section first.
