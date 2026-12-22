# Combine the speech engine bindings

## Goal

Talkie is going to be distributed as a small Tcl kit. This work comes first: it
cuts the duplicated C in the four engine bindings (`vosk`, `sherpa`, `genai`,
`ov`), puts Whisper and Silero VAD on one OpenVINO version, and lets Talkie
start without Vosk or sherpa-onnx installed.

## Scope / Non-goals

In scope: the four binding packages, `src/stt.tcl`, the code that loads them,
their tests, and the documents that describe them.

Every engine and model kind that works today keeps working: Vosk, whisper-ov on
CPU/NPU/GPU, Silero VAD, and sherpa-onnx streaming Zipformer, offline
transducer, offline CTC, SenseVoice, Moonshine, Whisper and Canary.

Not in scope: building the kit, relocating models, removing `/home/john` build
paths, changing default engines or devices, falling back from NPU to CPU for
Whisper, changing endpointing or VAD behavior, and `pa`, `audio` and `uinput`.

## Data model

### Packages after the change

| Package | Directory | Native libraries |
|---|---|---|
| `ov` | `src/ov/` | OpenVINO 2026.4 core, C API and GenAI, from `~/pkg/ov-genai-venv` |
| `sherpa` | `src/sherpa/` | sherpa-onnx C API, onnxruntime |
| `vosk` | `src/vosk/` | libvosk |

`src/genai/` goes away; its commands move into `ov`. `src/common/recognizer.h`
holds the shared recognizer layer and is compiled into each package. All three
packages compile as C++17, so the shared layer can catch exceptions from the
engine libraries.

### Recognizer handle

Every engine's create command returns a Tcl command with these subcommands:

| Subcommand | Result |
|---|---|
| `process <int16 mono PCM bytes>` | dict `partial <text> endpoint <0\|1>` |
| `final-result` | dict `text <text> confidence <number>` |
| `reset` | `ok` |
| `close` | `ok`, and the command is deleted |

The shared layer owns command creation and naming, subcommand dispatch,
argument checks, result dicts, the growable float buffer used by batch engines,
and cleanup. An engine supplies only: accept audio, produce the final text,
reset, and free.

### Sherpa offline models

One C constructor, `sherpa::create_offline`, replaces the six
`sherpa::create_offline_*_recognizer` commands. It fills
`SherpaOnnxOfflineRecognizerConfig` from field/value pairs through a C table of
field name, struct offset and type. A Tcl table keyed by model kind says which
files to find and which field each one fills, and replaces the six
`sherpa::load_*_model` offline loaders.

## Behavior contract

**`ov`**
- `ov::load_model`, `ov::version` and `ov::devices` keep their current
  interface. `get_best_token` is removed; only the retired grammar pipeline
  used it.
- `ov::create_whisper`, `ov::create_whisper_recognizer` and
  `ov::detect_whisper_dir` replace the `genai::` commands of the same names,
  with the same options and defaults, including the empty language and task for
  `*.en-*` model directories.
- `require`-ing `ov` needs no OpenVINO entry in `LD_LIBRARY_PATH`. The NPU
  driver directory is still needed there for NPU use.

**`sherpa`**
- `sherpa::version`, `detect_kind`, `is_self_endpoint`, `load_auto`,
  `load_model` and `create_recognizer` (both streaming) keep their interface.
- Offline defaults are unchanged: `greedy_search`, 4 active paths, provider
  `cpu`, 2 threads, SenseVoice language `auto` with ITN on, Whisper task
  `transcribe` with an empty language, Canary `en` to `en` with punctuation on.
- File selection is unchanged for every kind, including the int8 preference and
  Whisper's `<prefix>-tokens.txt`.
- Transcripts are no longer cut at 4,096 (streaming) or 16,384 (offline) bytes.

**`vosk`**
- `vosk::create -path <dir> -rate <hz>` returns a recognizer handle that owns
  its model, so `close` frees both. It replaces `vosk::load_model`, the separate
  model command, and the `configure` and `info` subcommands.
- Vosk's JSON is parsed inside the package. `partial`, `text` and `confidence`
  are returned in the common form above.
- Confidence keeps today's scale: values up to 1.0 are multiplied by 100 and
  others pass through.
- When Vosk ends an utterance inside `process`, the finished text is kept and
  placed before later partials and the final text, until `final-result` or
  `reset` clears it. The final confidence is the highest of the joined parts.
  Today that text is lost. Because the partial then stays non-empty, the
  existing partial-stability rule can end the segment after
  `partial_stable_seconds`; that is accepted.

**`stt.tcl`**
- `stt::create`, `process`, `final`, `reset` and `destroy` keep their
  signatures and results. The JSON handling and result normalizing are removed.

**Application**
- `talkie.tcl` no longer loads Vosk at startup, and `src/vosk.tcl` is deleted
  (nothing calls it). An engine's package loads only when that engine is
  selected; `ov` also loads when Silero is selected.
- The Vosk "Beam" and "Lattice Beam" sliders and the config defaults
  `vosk_beam`, `vosk_lattice` and `sherpa_max_active_paths` are removed. None of
  them reaches an engine. A config file that still has them loads normally.
- `tools/precompile-whisper.tcl` and `tools/test-whisper-npu-isolated.sh` load
  `ov` in place of `genai`.
- `talkie.sh` and `run-tests.sh` drop `~/pkg/openvino-src` from
  `LD_LIBRARY_PATH`.
- `make build` builds `pa`, `audio`, `uinput`, `ov`, `sherpa` and `vosk`.
  Today it skips `sherpa` and `genai`.

**Deleted files**
- `src/genai/`, `src/vosk.tcl`, `src/sherpa-onnx/` (an older copy nothing
  loads), `src/vosk/speech_transcription_example.tcl` and `src/vosk/tests/`.
  Those Vosk scripts use the removed interface, and some use a `-callback`
  option that no longer exists. `src/vosk/tests/vosk.test` replaces them.
- `src/tests/mocks/vosk.tcl` and its package index line; no test uses it.

## Failure contract

| Condition | Result |
|---|---|
| Missing or invalid model directory or file | Tcl error naming the path or the missing file |
| Unknown option, or missing required option | Tcl error naming the option |
| `-rate` of zero or less | Tcl error |
| Non-integer rate such as `44100.0` | Accepted and truncated |
| `process` with fewer than 2 bytes | No audio is added; the usual result dict is returned |
| Whisper decode throws | Tcl error with OpenVINO's message; the buffered audio is cleared |
| Any C++ exception, such as a corrupt sherpa model file | Caught in the binding and returned as a Tcl error. Today a corrupt sherpa model aborts Talkie |
| An engine library calls `exit` or `abort` itself | Not handled |
| A create call fails partway | Everything allocated so far is freed |
| Selected engine's package or library is missing | The existing startup warning; the GUI still opens |
| Silero model fails to load | Existing order: retry on CPU, then the energy threshold |
| Silero is selected and the `ov` package is missing | Energy threshold. Today `package require ov` in `engine.tcl` is outside the fallback, so the speech engine fails too |

## Binding constraints

- Tcl 9 only. Packages are built with `/home/john/bin/critcl` and link
  `-ltclstub` from `/home/john/pkg/install/lib`. Do not use `critcl::cproc` with
  a `Tcl_Obj*` return type; it crashes on Tcl 9.
- `ov` links `libopenvino.so.2641`, `libopenvino_c.so.2641` and
  `libopenvino_genai.so.2641` with `DT_RPATH` (`--disable-new-dtags`), as
  `genai` does now, because the libraries load each other. The C API headers are
  in the venv at `openvino/include/openvino/c`; the GenAI headers are in
  `~/pkg/openvino.genai-2026.4/src/cpp/include`.
- `ov.tcl`, `sherpa.tcl` and `vosk.tcl` are C today and will be compiled as C++.
- `.gitignore` ignores directories named `include`, `lib`, `bin` and `models`,
  so the shared header cannot live under `src/include/`.
- Current binding sizes: `vosk.tcl` 401 lines, `sherpa.tcl` 593,
  `sherpa_procs.tcl` 162, `genai.tcl` 213, `genai_procs.tcl` 31, `ov.tcl` 825.
- Measured on 2026-12-22: the existing `ov` binding pointed at 2026.4 gave the
  same Silero results as on 2026.0 (peak probability 0.99998, 217 speech chunks
  on a 7 s clip, none on silence), with Whisper running in the same process.
- Silero does not run on the NPU. On 2026.4 with driver 1.39.1, loading each of
  the three Silero files on the NPU returned a Tcl error in two of two runs, and
  the CPU retry worked for `silero_vad_ifless.onnx`. The segfault recorded in
  `docs/npu-matrix-2026-11-28.md` did not recur.
- A C++ caller can catch the exception sherpa-onnx throws for a corrupt model
  (tested with `SherpaOnnxCreateOfflineRecognizer`).
- Whisper `base.en` on CPU decodes the same 7 s clip in about 245 ms.
- Baseline: `src/tests/run-tests.sh` 189 passed, 0 skipped, 0 failed (42 s);
  `src/sherpa/tests/sherpa.test` 17 passed.
- `src/test_vad_silero.tcl` has one failure on `main`: "state updated" expects
  the model state to change on silence, but the code deliberately freezes it.
  The test is corrected to expect the frozen state.
- The app runs from the main checkout, and built packages and models are
  gitignored. A separate worktree needs its own build and a link to `models/`.
- The branch is `combine-bindings` and lands with `land combine-bindings`. The
  repo has no commit hooks.

## Testing

Existing tests stay, with `genai::` references moved to `ov::`. The JSON
confidence tests in `stt_contract.test` move to the Vosk package. New or changed
tests:

- each handle, for every engine: `process` and `final-result` return the common
  dict keys
- `close` deletes the handle command
- `process` with 0 and 1 bytes → normal result dict
- unknown subcommand → error naming it
- corrupt sherpa model files, offline and streaming → Tcl error, process survives
- Silero selected with `ov` unavailable → the energy threshold is used and the
  speech engine starts
- every sherpa offline kind transcribes through `sherpa::load_auto`
- `sherpa::create_offline` with an unknown field → error naming the field
- Vosk transcribes a known clip
- Vosk text finished inside `process` appears in the next final result
- Vosk text containing escaped characters is unescaped
- Vosk confidence at or below 1.0 is scaled; larger values pass through
- `reset` clears Vosk's kept text and the batch buffers
- `ov` loads with no OpenVINO path in `LD_LIBRARY_PATH`
- Silero and Whisper run in one process, with Silero unchanged afterward
- `src/ov/test_ov.tcl` drops its `get_best_token` case, and its model cases use
  the Silero model instead of the deleted `models/gec/` one
- the app starts with whisper-ov selected and the `vosk` and `sherpa` packages
  unavailable
- a config file containing the removed keys loads

Documents to update with the code: `README.md`, `CLAUDE.md`, `MODELS.md`,
`docs/VOSK_PARAMETERS.md` and `tools/NPU-BUILD-GUIDE.md`.
