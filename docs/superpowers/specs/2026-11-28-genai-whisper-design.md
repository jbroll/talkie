# GenAI Whisper Engine Design

## Goal

Add a third in-process speech engine, `whisper-ov`, that transcribes utterances with OpenVINO GenAI's `WhisperPipeline` on CPU, selectable in Settings like `vosk` and `sherpa-onnx`, reusing the existing `stt::` dispatch, VAD endpointing, and uinput typing without touching them.

## Scope / Non-goals

- In scope: one engine (`whisper-ov`), one model (the already-downloaded `whisper-large-v3-turbo-int8-ov`, moved to `models/whisper-ov/`), CPU device, English transcribe, `stt::` + registry + config + UI wiring, one integration test.
- Non-goals: NPU enablement (blocked on firmware; follow-up), streaming partials (Whisper is batch; `process` buffers, `final-result` decodes), multilingual/task UI options, additional models (small.en etc. work unchanged later — same binding, new dir), Python at runtime (binding is critcl C, dlopens `libopenvino_genai`).

## Data model

- Model dir `models/whisper-ov/<name>/` containing OpenVINO IR: `openvino_encoder_model.{xml,bin}`, `openvino_decoder_model.{xml,bin}`, `openvino_tokenizer.{xml,bin}`, `openvino_detokenizer.{xml,bin}`, `tokenizer.json`, `config.json`. Detected by `openvino_encoder_model.xml` presence (new `genai::detect_whisper_dir`).
- Runtime handle: Tcl object command (critcl, same lifecycle pattern as `sherpa.tcl` offline ctx) holding `ov_genai_whisper_pipeline*` + growable float32 buffer (16 kHz mono, normalized to [-1,1]) + input sample rate + closed flag.
- Config keys (new, `src/config.tcl` defaults + `config_model_change` trace like `sherpa_modelfile`): `whisperov_modelfile` (default `whisper-large-v3-turbo-int8-ov`), `whisperov_device` (default `CPU`), `whisperov_lib` (default empty = auto-resolve: glob `~/pkg/ov-genai-venv/lib/python*/site-packages/openvino_genai/libopenvino_genai.so.*`, first hit; explicit path overrides; `file normalize` for `~`). UI: append `whisper-ov` to `::speech_engines` (`src/ui-layout.tcl:39`).

## Behavior contract

- `genai::create_whisper -path DIR -rate HZ -device DEV -lib PATH -language LANG -task TASK` → handle. Resolves `libopenvino_genai` (explicit `-lib` or auto-glob), `dlopen`s `libopenvino.so.2641` from `<genai_dir>/../openvino/libs/` first (`RTLD_NOW|RTLD_GLOBAL`), then the genai lib; `dlsym`s the 8 C functions (Appendix). Creates pipeline with `ov_genai_whisper_pipeline_create(dir, device, 0)` (third arg = property count, 0 = none), then builds a whisper generation config (`create` → `set_language("en")` → `set_task("transcribe")` → `pipeline_set_generation_config` → free config). Errors if dir lacks IR files, `dlopen`/`dlsym` fails (naming path+symbol), or pipeline creation fails.
- `handle process PCM_BYTES` → `{partial {} endpoint 0}` always. Appends int16 samples, resampling device-rate → 16 kHz float (linear, in C) into the buffer. Never blocks on inference. Buffer is utterance-bounded by VAD (typical ≤ 30 s; GenAI auto-chunks longer audio; measured CPU RTF 0.32, so no background thread — same tradeoff as sherpa offline models).
- `handle process PCM_BYTES` → `{partial {} endpoint 0}` always. Appends int16 samples, resampling device-rate → 16 kHz float (linear, in C) into the buffer. Never blocks on inference.
- `handle final-result` → `{text T}`. Calls `ov_genai_whisper_pipeline_generate` with NULL config over the buffered audio, returns `texts[0]`, clears buffer. Empty buffer → `{text {}}` without calling generate.
- `handle reset` → clears buffer, returns `ok`. `handle close` → frees pipeline, deletes command.
- `stt::create whisper-ov ...` forwards `-rate`, `-device` (from `whisperov_device`), `-lib`, `-language`/`-task` fixed to `en`/`transcribe`.
- Registry (`src/engine.tcl`): `whisper-ov,type critcl`, `model_dir whisper-ov`, `model_config whisperov_modelfile`, `endpointing external`, `emits_partials no`. Engine init resolves `models/whisper-ov/<whisperov_modelfile>` like sherpa does.

## Failure contract

- Missing model dir or IR files → `stt::create` throws; engine init already degrades to GUI warning (existing path, `engine.tcl` catch), no new handling.
- `libopenvino_genai` not found / `dlsym` missing → `genai::create_whisper` throws naming the path and symbol; surfaces as engine-unavailable, never a crash.
- `generate` returns non-OK → throw with status code; processing worker logs via its existing `catch` (`engine.tcl` `process_final`), utterance dropped, transcription continues.
- Empty/short audio → `{text {}}`, forwarded as empty final (existing `SEGMENT-END: empty result` path).

## Binding constraints

- `src/stt.tcl` contract shapes are fixed: `process` → `partial`/`endpoint` keys; `final` → `text` (+`confidence`, always 100 for this engine).
- `src/engine.tcl` registry keys and `is_registered`/`get_property` lookups; `config(endpointing)` value `external` flows to `should_finalize` unchanged.
- `src/config.tcl` defaults block style (`array set ::config [list ...]`), trace lines for hot-swap (`config_model_change`).
- `src/ui-layout.tcl:39` `::speech_engines` list drives the Settings dropdown.
- critcl `package require critcl 3.1`; C entry points resolved at runtime with `dlopen`/`dlsym` against `whisper_pipeline.h` / `whisper_generation_config.h` rev 2026.4 (signatures: create/generate/get_text_at two-call idiom/free listed in design notes; only these 8 functions are used).
- GenAI consumes 16 kHz float mono in [-1,1]; resampling must happen before buffering (device rates are 44.1/48 kHz).
- Test gate: `cd src/tests && tclsh all_tests.tcl`.

## Testing

- `src/tests/genai_whisper_contract.test`: loads `genai` package, creates recognizer on `models/whisper-ov/whisper-large-v3-turbo-int8-ov` (skip if absent; model is `mv`ed there once from `~/pkg/models/whisper-large-v3-turbo-int8-ov`, `models/` is gitignored), feeds full `test_audio/voice-sample.wav` (26.3 s, 44100 Hz mono int16), asserts `process` returns empty partial + endpoint 0, `final-result` text contains `sample voice recording` (verified transcript from the CPU spike run), `reset` clears (second `final-result` is empty), unknown model dir → error.
- Full suite green: `cd src/tests && tclsh all_tests.tcl` (new test included via `all_tests.tcl`).

## Appendix: C API signatures (openvino.genai rev 2026.4, `src/c/include/openvino/genai/c/`)

```c
ov_status_e ov_genai_whisper_pipeline_create(const char* models_path, const char* device,
    const size_t property_args_size, ov_genai_whisper_pipeline** pipeline, ...);
void ov_genai_whisper_pipeline_free(ov_genai_whisper_pipeline* pipeline);
ov_status_e ov_genai_whisper_pipeline_generate(ov_genai_whisper_pipeline* pipeline,
    const float* raw_speech, size_t raw_speech_size,
    const ov_genai_whisper_generation_config* config,   /* NULL = pipeline default */
    ov_genai_whisper_decoded_results** results);
ov_status_e ov_genai_whisper_generation_config_create(ov_genai_whisper_generation_config** config);
ov_status_e ov_genai_whisper_generation_config_set_language(ov_genai_whisper_generation_config* config, const char* language);
ov_status_e ov_genai_whisper_generation_config_set_task(ov_genai_whisper_generation_config* config, const char* task);
ov_status_e ov_genai_whisper_pipeline_set_generation_config(ov_genai_whisper_pipeline* pipeline,
    ov_genai_whisper_generation_config* config);
void ov_genai_whisper_generation_config_free(ov_genai_whisper_generation_config* config);
ov_status_e ov_genai_whisper_decoded_results_get_text_at(const ov_genai_whisper_decoded_results* results,
    size_t index, char* text /*NULL→size query*/, size_t* text_size);
void ov_genai_whisper_decoded_results_free(ov_genai_whisper_decoded_results* results);
```
Status `OK=0`; text getters use the two-call idiom (NULL buffer → size incl. NUL, then fill).
