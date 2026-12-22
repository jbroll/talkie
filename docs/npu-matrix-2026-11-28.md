# Silero VAD NPU matrix (2026-11-28)

> Historical note (2026-11-29): the GEC models measured below were removed from
> the tree on 2026-11-29. GEC never worked well and was unwired from the app, so
> the GEC rows are kept only as historical measurements proving the OpenVINO NPU
> compile path works.

> Correction (2026-12-22): Silero VAD does run on the NPU. The failures below come
> from the published model's `If` node and open input sizes. The 16 kHz network
> extracted by `tools/convert-silero-vad.py` compiles and matches the CPU, and
> Talkie now uses it. The CPU retry and energy threshold fallback are gone.

Measured on the development laptop to decide whether `vad_device = NPU` is
usable for Silero VAD. The short answer is no: only one of the three bundled
Silero ONNX files is readable by the OpenVINO ONNX frontend, and that variant
fails to compile for the NPU with a bare `GENERAL_ERROR`. Keep the default
`vad_device = CPU`.

## Environment

| Item | Value |
|---|---|
| CPU | Intel Core Ultra 7 155H (Meteor Lake) |
| NPU | PCI `8086:7d1d`, `/dev/accel0`, user in `video` group |
| NPU driver | `intel_vpu` 1.0.0 (kernel 6.18.55_1) |
| OpenVINO (`ov` critcl package) | 2026.0.0-20585-0eb9180da04-2024.4 |
| OpenVINO (genai venv, supplementary probe) | 2026.4.1-22982-e213a147257-releases/2026/4 |
| Runtime libs | `$HOME/pkg/openvino-src/bin/intel64/Release`, `$HOME/pkg/linux-npu-driver/build/lib` |

`ov::devices` reports `CPU NPU` when both directories are on
`LD_LIBRARY_PATH`; without them only `CPU` appears.

## Matrix — `ov::load_model` (OpenVINO 2026.0.0)

| Model | CPU | NPU | NPU error | OV version |
|---|---|---|---|---|
| `models/vad/silero_vad.onnx` | FAIL (read) | FAIL (read) | `Failed to read model ... for NPU: GENERAL_ERROR (-1)` | 2026.0.0-20585 |
| `models/vad/silero_vad_16k.onnx` | FAIL (read) | FAIL (read) | `Failed to read model ... for NPU: GENERAL_ERROR (-1)` | 2026.0.0-20585 |
| `models/vad/silero_vad_ifless.onnx` | OK | FAIL (compile) | `Failed to compile model ... for NPU: GENERAL_ERROR (-1)` | 2026.0.0-20585 |
| `models/gec/electra-small-generator.onnx` | OK | OK | — | 2026.0.0-20585 |
| `models/gec/distilbert-punct-cap.onnx` | OK | OK | — | 2026.0.0-20585 |

The two GEC rows are controls: they confirm the NPU plugin, driver, and
`NPU_COMPILER_TYPE=PLUGIN` setup work on this host. The failure is specific to
the Silero models, not to NPU compilation in general.

## Error interpretation

- `silero_vad.onnx` and `silero_vad_16k.onnx` never reach the NPU. The ONNX
  frontend cannot convert `Conv` nodes inside `If` branches because the input
  rank is not static, so `ov_core_read_model` fails on CPU as well. The C API
  only surfaces `GENERAL_ERROR (-1)` with an empty `ov_get_last_err_msg()`; the
  detailed frontend text is available from the Python API:
  `OpConversionFailure ... Conv-16 ... data.get_partial_shape().rank().is_static()`.
- `silero_vad_ifless.onnx` is the variant the app actually uses and it reads
  fine. NPU compilation fails with `GENERAL_ERROR (-1)` and no plugin detail;
  enabling `OV_LOG_LEVEL`/`OPENVINO_LOG_LEVEL` produced no extra output from the
  release C API. The error is the same shape as the known NPU limitation for
  this model family — unsupported ops/shapes for the NPU compiler — but the
  driver does not name them.

### Supplementary probe (OpenVINO 2026.4.1 Python, not the Talkie runtime)

| Model | CPU | NPU |
|---|---|---|
| `silero_vad_ifless.onnx` | OK | SEGFAULT (exit 139) during `compile_model` |

The same model that returns `GENERAL_ERROR` under 2026.0.0 crashes the process
under 2026.4.1. This reinforces keeping Silero on CPU: an NPU attempt is not
merely slow or unsupported, it can take the process down under a newer runtime.

## User-facing behavior after this change

`::vad::silero::init` now includes the device and model path in its error, and
`ov::load_model` includes them for read/compile failures. For example:

```
vad::silero::init failed (NPU models/vad/silero_vad_ifless.onnx): Failed to compile model models/vad/silero_vad_ifless.onnx for NPU: GENERAL_ERROR (-1) (NPU unsupported, using CPU)
```

`engine.tcl` already catches this and retries on CPU, then falls back to the
energy threshold if CPU also fails. No fallback logic changed. With the current
files, NPU selection falls back to working CPU VAD for `silero_vad_ifless.onnx`;
the other two variants fail on CPU as well and end at the threshold fallback.

## Reproduction

```bash
export LD_LIBRARY_PATH="$HOME/pkg/openvino-src/bin/intel64/Release:$HOME/pkg/linux-npu-driver/build/lib:$LD_LIBRARY_PATH"
cd src/tests && /home/john/bin/tclsh vad_npu_matrix.test
```

The test loads `silero_vad_ifless.onnx` on CPU, checks that read and init
errors name the model and device, and (when NPU is available) checks the same
for each bundled Silero model on NPU. NPU assertions are skipped when
`ov::devices` does not contain `NPU`.

## Whisper-ov (OpenVINO GenAI) NPU matrix

Whisper-ov is the in-process GenAI binding in `src/genai` (venv OpenVINO
2026.4.1). The model is `models/whisper-ov/whisper-large-v3-turbo-int8-ov`.
Probes ran on the same host (NPU `8086:7d1d`, `intel_vpu` 1.0.0) with
`LD_LIBRARY_PATH=$HOME/pkg/linux-npu-driver/build/lib`.

| Device | Result | Detail |
|---|---|---|
| `CPU` | OK | `WhisperPipeline` creates and decodes; this stays the default |
| `NPU` | SEGFAULT / clean FAIL | See below; not usable in-process |
| `HETERO:NPU,CPU` | FAIL | `L0 pfnQueryNetworkCreate2 result: ZE_RESULT_ERROR_UNSUPPORTED_VERSION (0x78000002)` |
| `GPU` | FAIL | `[GPU] Context was not initialized for 0 device` |

The recorded NPU failure (2026-11-28) is a segmentation fault inside the
Intel Level Zero driver while constructing the pipeline, before OpenVINO can
return an error to Tcl:

```
strlen
L0::DiskCache::computeKey
...
zeGraphCreate2
...
ov::genai::WhisperPipelineStatefulImpl::WhisperPipelineStatefulImpl
```

The crash is in the driver UMD's disk-cache key computation (empty/short key
passed to `strlen`), reached through `zeGraphCreate2` during
`WhisperPipelineStatefulImpl` construction. Tcl `catch` cannot intercept a
SIGSEGV; the whole process dies.

Re-running the probe for this document produced a clean
`ZE_RESULT_ERROR_UNSUPPORTED_FEATURE (0x78000003)` from Level Zero instead of
the segfault, so the failure mode is not stable across runs. Either way NPU is
not a supported path: it either fails to compile or takes the process down.
`HETERO:NPU,CPU` is not a workaround (unsupported version), and GPU is not
initialized for device 0. Keep `whisperov_device = CPU`.

### Isolation harness

`tools/test-whisper-npu-isolated.sh` runs each device in a separate
`tclsh` child, so a driver crash cannot kill the caller. It probes `CPU`,
then `NPU`, `HETERO:NPU,CPU`, and `GPU` once each (about 5 s), prints one
`<device>: rc=<n>` line per probe, and exits:

- `0` — CPU works (NPU may fail cleanly)
- `1` — CPU probe failed or the harness could not start
- `2` — the NPU child died from a signal (driver crash)

`src/tests/genai_npu_guard.test` covers the CPU path, the empty-device CPU
fallback, and the out-of-process probe. Run it with:

```bash
cd src/tests && /home/john/bin/tclsh genai_npu_guard.test
```

## Driver upgrade 1.28.0 → 1.39.1 (2026-11-28)

The earlier NPU failures were a driver packaging problem, not an NPU or model
limitation. With linux-npu-driver 1.39.1 — and the OpenVINO compiler plugins
placed next to the UMD — whisper-ov creates and decodes on the NPU
in-process.

### Root causes

- **UMD/loader version skew versus OpenVINO 2026.4.1.** The 1.28.0 install's
  Level Zero UMD and loader were too old for the NPU plugin shipped with
  OpenVINO 2026.4.1. This surfaced as
  `ZE_RESULT_ERROR_UNSUPPORTED_VERSION` / `UNSUPPORTED_FEATURE` and, during
  `WhisperPipelineStatefulImpl` construction, as a segfault in
  `L0::DiskCache::computeKey`.
- **Missing compiler .so files next to the UMD.** The 1.28.0 install shipped
  `libze_intel_npu.so` but not
  `libopenvino_intel_npu_compiler{,_loader}.so`. With
  `ZE_INTEL_NPU_LOGLEVEL=INFO` the plugin logged
  `Failed to load driver compiler`, which produced the misleading
  `ZE_RESULT_ERROR_UNSUPPORTED_FEATURE` and the eventual crash. The compiler
  libraries (pinned from the `ov-genai-venv` OpenVINO 2026.4.1 tree) are now
  deployed alongside the UMD.

### What was built

- Worktree `~/pkg/npu-driver-1.39`, checked out at linux-npu-driver
  `v1.39.1`.
- CMake defaults as shipped: `Release` build, validation **ON**, compiler
  **OFF** (the OpenVINO compiler plugins are supplied separately, see above).
- Level Zero 1.34.0 pulled in through FetchContent.

### What was deployed

- The 1.39.1 `.so` set plus the compiler `.so` files in the canonical
  `~/pkg/linux-npu-driver/build/lib`.
- Symlinks repointed to the new libraries. The old 1.28.0 `.so` files remain
  alongside, with a full copy in `lib-1.28-bak`.

### Measured results

| Check | Result |
|---|---|
| `NPU_COMPILER_VERSION` | `524293` (was `0`) |
| `ov::devices` | `CPU NPU` |
| ELECTRA (`models/gec/electra-small-generator.onnx`) on NPU | OK |
| `genai::create_whisper -device NPU` | OK (previously segfaulted) |
| Whisper NPU decode, 7 s 44.1 kHz clip | 2465 ms, correct transcript |
| Whisper CPU decode, same clip | 4733 ms, correct transcript |
| Silero VAD on NPU | still fails |

Silero remains on CPU by design: the model hits a dynamic `Pad` dimension and
the static-shape reshape runs into the vpux `If`-op limit. This is a model
limitation, not a driver one; do not attempt model surgery for it.

### Firmware note

The installed `vpu_40xx` firmware from `linux-firmware-20260810` predates the
verified 20261028 firmware set. It works with driver 1.39.1, but upgrade the
firmware if NPU instability appears.

## Whisper model matrix on NPU (7 models × 5 clips, 2026-11-28)

All seven installed whisper-ov models, decoded in-process on the NPU
(linux-npu-driver 1.39.1, OpenVINO GenAI 2026.4.1). Times are milliseconds;
`CREATE` is pipeline construction. Clips: `head7` = first 7 s of
`test_audio/voice-sample.wav`, `mid7` = 7 s from the middle, `cmd2` = 2 s
command clip, `full26` = the full 26 s sample, `sil2` = 2 s of silence.

| Model | Size | CREATE | head7 | mid7 | cmd2 | full26 | sil2 |
|---|---|---|---|---|---|---|---|
| `whisper-tiny.en-int8-ov` | 47M | 1–6 s | 236 | 138 | 73 | 340 | 56 |
| `whisper-base.en-int8-ov` | 81M | 8 s | 381 | 278 | 148 | 562 | 111 |
| `whisper-small.en-int8-ov` | 245M | 30 s | 949 | 580 | 385 | 1383 | 326 |
| `distil-small.en-int8-ov` | 172M | 1.5–19 s | 467 | 353 | 265 | 680 | 248 |
| `whisper-large-v3-turbo-int4-ov` | 456M | 374 s | 2522 | 2214 | 2030 | 2898 | 1985 |
| `whisper-large-v3-turbo-int8-ov` | 790M | 157 s | 2284 | 1675 | 1498 | 2221 | 1469 |
| `whisper-medium-int8-ov` | 748M | 83 s | 2154 | 1541 | 929 | 2917 | 824 |

Transcripts are correct for every speech clip; only the silence clips
hallucinate (typically "you"), which VAD gating in the app discards.

Conclusion: `whisper-base.en-int8-ov` (81M, 8 s create, 381 ms for the 7 s
head clip) beats the 600 ms adopt target and is the default whisper-ov model;
`whisper-large-v3-turbo-int8-ov` remains available as an opt-in.

## English-only (`.en-*`) model kwargs fix

The GenAI binding previously always passed `language` and `task` to
`WhisperPipeline::generate`. English-only models — directories matching
`*.en-*`, such as `whisper-base.en-int8-ov` — have no `<|en|>` /
`<|transcribe|>` tokens, so those kwargs produced wrong or empty output.

`src/genai/genai.tcl` now omits each kwarg when it is empty (`""`), and
`src/genai/genai_procs.tcl` auto-clears both for model directories matching
`*.en-*`. Multilingual models keep the existing defaults (`en`, `transcribe`).
This is why the `.en` models in the matrix above decode correctly.

## GPU experiment (2026-11-28)

Intel compute-runtime `26.40.40196.8` + IGC `2.42.6` debs were extracted
without root (`ar x` + `tar --zstd`) into `~/pkg/intel-gpu/root`, then OpenCL was
pointed at the extracted ICD. The GPU enumerates only after `OCL_ICD_VENDORS`
points at the corrected `intel.icd`; the system-installed ICD is not used.

| Model | Clip | NPU (ms) | GPU (ms) |
|---|---|---|---|
| `whisper-base.en-int8-ov` | head7 | 381 | 368 |
| | cmd2 | 278 | 566 |
| | full26 | 562 | 843 |
| `whisper-tiny.en-int8-ov` | head7 | 236 | 215 |
| | cmd2 | 73 | 130 |
| | full26 | 340 | 868 |

Verdict: stay on the NPU. GPU is equal-or-worse — within noise on the shortest
clip, clearly slower on the longer ones — and needs an extra stack: both
`LD_LIBRARY_PATH` and `OCL_ICD_VENDORS` must point at the extracted runtime.
Both exports are wired into `src/talkie.sh` and `GPU` is selectable in
Settings (`whisperov_devices`), so the GPU path works from a normal app
launch as a fallback (verified: base.en 554 ms on head7 through the app
path). VAD stays CPU-only; `ov::devices` (system OV 2026.0.0) reports
`CPU NPU`.

## Large-model follow-ups (2026-11-29)

| Model | Size | CREATE | head7 | mid7 | cmd2 | full26 | sil2 |
|---|---|---|---|---|---|---|---|
| `distil-large-v3-int8-ov` | ~800M | 149 s | 2024 | 1575 | 1471 | 1911 | 1457 |
| `whisper-large-v3-int8-ov` | ~1.6G | 100 s | FAIL | FAIL | FAIL | FAIL | FAIL |

Transcripts correct where decoding ran. `distil-large-v3` is rejected: its
32-layer encoder dominates on the NPU, landing at turbo-class speed with no
advantage over `small.en` (949 ms) or `base.en` (381 ms). `large-v3` compiles
but every generate fails with `ZE_RESULT_ERROR_UNINITIALIZED` (driver is not
initialized) — the full 32-layer decoder state does not fit NPU device
memory. NPU health confirmed by a passing turbo control in the same session.
Default stays `whisper-base.en-int8-ov`.

## Vosk vs AI engines (2026-11-29)

Same five clips, same host, one goal: pick the default STT engine on merit
rather than history. Times are milliseconds.

| Clip | Vosk lgraph (CPU, streaming) | parakeet-ctc (CPU, 4 threads) | whisper base.en (NPU) |
|---|---|---|---|
| head7 | 5740 | 103 | 381 |
| mid7 | 3770 | 103 | 278 |
| cmd2 | 2405 | 35 | 148 |
| full26 | 6473 | 409 | 562 |
| sil2 | 1361 | — (empty) | 111 |

Methodology: streaming engines (Vosk) are timed end-to-end, including feeding
the audio in chunks, because that is the path the app uses. Batch engines
(parakeet-ctc, whisper-ov) are timed at the final result, since they decode
once when the utterance ends. This is why an earlier 149 ms Vosk figure was
wrong — it excluded chunk feeding and did not reflect real use.

Transcript quality matters as much as the numbers. Vosk lgraph returns
lowercase, unpunctuated text with edge garbage: `"the"` prepended and a
phantom `"john"` tail, and `"the"` on the silence clip. parakeet-ctc returns
correctly cased, punctuated text (`"Hi there. This is a sample voice
recording..."`) and empty output on silence. For comparison at 4 threads,
moonshine-tiny decodes at 279/146/27/657 ms with empty silence but edge
hallucinations, and canary-flash at 705/661/219/3795 ms with correct text.

Decision: default `speech_engine = sherpa-onnx` with
`sherpa_modelfile = sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8`
(parakeet-ctc), verified through the `stt` path with `lookback_seconds = 0.5`.
An existing `~/.talkie.conf` keeps its saved values.
