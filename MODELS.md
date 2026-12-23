# Speech Models

Talkie has four in-process engines: **vosk** (Kaldi, streaming),
**sherpa-onnx** (auto-detects the model kind), **whisper-ov** (OpenVINO
GenAI, CPU or NPU) and **whisper-cpp**. The default is **sherpa-onnx** with
Parakeet 110M (`sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8`), which a kit contains.

Put models under `models/<engine>/`. For `sherpa-onnx`, drop **any** supported model
directory into `models/sherpa-onnx/` — they all appear together in the Settings →
Model dropdown, and the engine detects the kind automatically (`sherpa::detect_kind`).

Settings lists engines from `engine_registry` (`src/engine.tcl`) and models by
scanning `models/<engine>/`. A new engine appears after adding its registry entry,
its `stt::` dispatch case, and its `models/<dir>/` directory. A new model appears
after dropping its directory into the matching `models/<engine>/` folder.

## Downloads

| Engine | Name in Talkie | Model | Size |
|---|---|---|---|
| `whisper-ov` | Whisper tiny | `whisper-tiny.en-int8-ov` | 49 MB |
| `whisper-ov` | Whisper base | `whisper-base.en-int8-ov` | 85 MB |
| `whisper-ov` | Distil small | `distil-small.en-int8-ov` | 180 MB |
| `whisper-ov` | Whisper small | `whisper-small.en-int8-ov` | 257 MB |
| `whisper-ov` | Whisper large turbo | `whisper-large-v3-turbo-int8-ov` | 828 MB |
| `whisper-cpp` | Whisper tiny | `ggml-tiny.en.bin` | 78 MB |
| `whisper-cpp` | Whisper base | `ggml-base.en.bin` | 148 MB |
| `whisper-cpp` | Parakeet v3 compact | `ggml-parakeet-tdt-0.6b-v3-q4_k.bin` | 416 MB |
| `whisper-cpp` | Whisper small | `ggml-small.en.bin` | 488 MB |
| `whisper-cpp` | Whisper medium | `ggml-medium.en-q5_0.bin` | 539 MB |
| `whisper-cpp` | Whisper large turbo | `ggml-large-v3-turbo-q5_0.bin` | 574 MB |
| `whisper-cpp` | Parakeet v3 | `ggml-parakeet-tdt-0.6b-v3-q8_0.bin` | 669 MB |
| `whisper-cpp` | Whisper large | `ggml-large-v3-q5_0.bin` | 1081 MB |
| `sherpa-onnx` | Moonshine tiny | `sherpa-onnx-moonshine-tiny-en-int8` | 124 MB |
| `sherpa-onnx` | Canary 180M | `sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8` | 207 MB |
| `sherpa-onnx` | Moonshine base | `sherpa-onnx-moonshine-base-en-int8` | 287 MB |
| `sherpa-onnx` | Parakeet v2 | `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` | 661 MB |
| `sherpa-onnx` | Parakeet v3 | `sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8` | 672 MB |

Settings, and every message in the window, use the name in the second column. The settings file and the `models/` folder use the third. A model without a short name appears under its own.

Settings lists them together with the installed models, by family and then by size, and marks them with a download icon. Choosing one downloads it, shows the progress in a row under the partial-text line, and then loads it. If the model in the settings is missing and is one of these, the window offers it with a button that has the same icon. Nothing is downloaded before you click. Cancel or Quit stops a download and removes its files.

Downloads need `curl`, or `wget` when there is no `curl`, and `sha256sum`. The files come from Hugging Face, from fixed versions listed in `src/models.tcl` with their SHA-256. A model appears under its own name only when every file matches; before that it is `<name>.part`. A failed download shows the address and the reason, and choosing the model again retries. In a checkout the models go to `models/`, or the folder `TALKIE_MODELS` names. [docs/install.md](docs/install.md#models) says where a kit keeps them.

## sherpa-onnx model kinds

| Kind | Files | Endpointing | Notes |
|---|---|---|---|
| online-transducer | encoder/decoder/joiner (`chunk`/`streaming`) | self | streaming, live partials |
| offline-transducer | encoder/decoder/joiner | external (batch) | Parakeet TDT, offline Zipformer |
| offline-ctc | single `model.onnx` | external (batch) | Parakeet CTC, NeMo/Zipformer/WeNet CTC |
| moonshine | preprocess/encode/uncached/cached | external (batch) | fast English |
| whisper | `*-encoder`/`*-decoder` + `*-tokens.txt` | external (batch) | robust, multilingual |
| sense-voice | single `model.onnx` | external (batch) | fast, multilingual, ITN |
| canary | encoder/decoder + tokens | external (batch) | NVIDIA, multilingual (needs matching `src_lang`) |

Streaming models give word-by-word partials and finalize themselves. Offline (batch)
models buffer the utterance and decode once when the VAD/partial-stability logic
decides speech has ended; decode time scales with utterance length and
`sherpa_num_threads`.

## Recommended English models (verified)

Install into `models/sherpa-onnx/` (download from
<https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models>, `tar xjf`):

| Model | Kind | Quality (EN) | Latency | Punct/Case | Best for |
|---|---|---|---|---|---|
| `sherpa-onnx-moonshine-tiny-en-int8` | moonshine | good | ~0.18s / 7s clip | ✅ | fastest batch decode; edge hallucinations |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` | offline-transducer | best | ~0.6s / 7s @ 4 threads | ✅ | max English accuracy |
| `sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8` | offline-ctc | good | 103 ms / 7s clip @ 4 threads | ✅ | **default** — fast and correct |
| `sherpa-onnx-whisper-tiny.en` | whisper | good | moderate (autoregressive) | ✅ | robustness / multilingual family |
| `sherpa-onnx-whisper-small.en` | whisper | high | ~1.4s / 7s clip @ 4 threads (headless) | ✅ | **high-accuracy opt-in** |
| `sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8` | canary | high | fast | ✅ | multilingual (en/es/de/fr) |
| `sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-*` | sense-voice | fair (EN) | very fast | ✅ (+ITN) | speed / multilingual, ITN (numbers→digits) |
| `sherpa-onnx-streaming-zipformer-en-2023-06-26` | online-transducer | fair | real-time partials | ❌ (ALL-CAPS) | live word-by-word, lowest latency |

Latencies are indicative (int8, fast multi-core CPU). Parakeet decode speed depends
heavily on `sherpa_num_threads` (2→4 threads ≈ 3.6× faster).

## Install helpers
- `tools/install-sherpa-onnx-lib.sh <url>` — the sherpa-onnx C shared library + headers (required for the engine).
- `tools/install-parakeet-model.sh` — Parakeet TDT 0.6B into `models/sherpa-onnx/`.
- `tools/install-whisper-bench-models.sh` — Whisper small.en / turbo / distil-large-v3 (sherpa-onnx layout) into `models/sherpa-onnx/`.

## whisper-ov (OpenVINO GenAI, in-process)

Select `whisper-ov` in Settings → Speech Engine. The default model is
`models/whisper-ov/whisper-base.en-int8-ov` (OpenVINO IR, from
`OpenVINO/whisper-base.en-int8-ov` on HF): on the NPU it decodes the 7 s head
clip in ~0.38 s and the full 26 s clip in ~0.56 s. Batch engine: buffers the
utterance, decodes once at end-of-speech. Set `whisperov_device = NPU` to use
the NPU; the default is the CPU. `OpenVINO/whisper-large-v3-turbo-int8-ov` on HF
also works if you put it there, and is multilingual (NPU: ~2.2 s for 26 s audio;
CPU ~8.5 s).

### NPU compile cache

Loading a model on the NPU compiles it for the device: minutes for a large
Whisper (large-v3 compiles in ~2 min). The
compiled graph is cached on disk so repeat loads take seconds (large-v3:
~17 s from cache; base.en: ~2 s). The cache lives at
`$XDG_CACHE_HOME/talkie/ov` (default `~/.cache/talkie/ov`), configured via
`ov_cache_dir`, and is per-device (NPU/CPU compiles cache separately). Nine
models, up to large-v3, compiled to ~13 GB; the cache is safe to delete at any
time (cost: one recompile per model). Warm it up front, e.g. after adding a
model:

```bash
LD_LIBRARY_PATH=... tclsh tools/precompile-whisper.tcl
```

(`LD_LIBRARY_PATH` as in `src/talkie.sh`; pass a glob and/or device to limit
it: `tclsh tools/precompile-whisper.tcl "*large*" NPU`.)

One-time environment setup (the `ov` binding links the pip wheels):

```bash
python3 -m venv ~/pkg/ov-genai-venv
~/pkg/ov-genai-venv/bin/pip install openvino==2026.4.1 openvino-genai==2026.4.1.0 openvino-tokenizers==2026.4.1.0
# GenAI looks for the tokenizers extension beside its own lib:
ln -s ../openvino_tokenizers/lib/libopenvino_tokenizers.so \
  ~/pkg/ov-genai-venv/lib/python3*/site-packages/openvino_genai/
# The wheels have no GenAI headers:
git clone --depth 1 --branch 2026.4.1.0 https://github.com/openvinotoolkit/openvino.genai.git ~/pkg/openvino.genai-2026.4
make -C src/ov
```

## whisper-cpp (whisper.cpp, in-process)

Select `whisper-cpp` in Settings → Speech Engine, and pick your
NVIDIA, AMD or Intel GPU by name as its Device. It runs through Vulkan. Models are single `.bin` files; the
binding tells Parakeet from Whisper by the file header.

```bash
mkdir -p models/whisper-cpp
curl -fL --output-dir models/whisper-cpp -O \
  https://huggingface.co/ggml-org/parakeet-GGUF/resolve/main/ggml-parakeet-tdt-0.6b-v3-q8_0.bin
curl -fL --output-dir models/whisper-cpp -O \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin
```

Measured 2026-12-22 on an RTX 4070 with 80 LibriSpeech test-clean clips, clean
and with fan-like noise added at 5 dB. The time is the median for clips of 4 to
10 s. The last column counts 12 clips without speech.

| Model | Download | Word errors, clean / noisy | Time | Text from no speech |
|---|---|---|---|---|
| `ggml-parakeet-tdt-0.6b-v3-q8_0` (default) | 669 MB | 2.1% / 2.8% | 33 ms | 0 |
| `ggml-large-v3-turbo-q5_0` | 574 MB | 2.4% / 3.6% | 111 ms | 12 |
| `ggml-base.en` | 148 MB | 5.4% / 9.2% | 49 ms | 12 |

The counts include sound labels, which Talkie drops. Parakeet took 0.2 to 1.3 s
for clips of 2 to 25 s on Intel Arc (Meteor Lake) and on the Radeon built into a
Ryzen 7 7700, and 0.3 to 2.9 s on those machines' CPUs.

## Small models

Measured 2026-12-23 on the CPU of a Core Ultra laptop, with the same clips:

| Model | Size | Word errors, clean / noisy | Time | Text from no speech |
|---|---|---|---|---|
| Whisper tiny (`whisper-ov`) | 49 MB | 7.3% / 13.1% | 0.5 s | 12 of 12 |
| Whisper base (`whisper-ov`) | 85 MB | 5.3% / 9.4% | 0.8 s | 12 of 12 |
| Moonshine tiny | 124 MB | 5.2% / 12.7% | 0.2 s | 0 of 12 |
| Parakeet 110M (default) | 132 MB | 3.2% / 5.4% | 0.7 s | 0 of 12 |

## Silero VAD

Talkie loads `models/vad/silero_vad_16k.xml`, the 16 kHz network of Silero VAD
v6.2.1. It runs on the CPU and the NPU, in under 1 ms per 32 ms of audio on
either. The published model cannot run on the NPU: it chooses between its 16 kHz
and 8 kHz networks with an `If` node, and leaves its input sizes open.
`tools/convert-silero-vad.py` extracts the 16 kHz network with fixed sizes:

```bash
mkdir -p models/vad
curl -fL -o models/vad/silero_vad_ifless.onnx \
  https://raw.githubusercontent.com/snakers4/silero-vad/v6.2.1/src/silero_vad/data/silero_vad_op18_ifless.onnx
~/pkg/ov-genai-venv/bin/python tools/convert-silero-vad.py \
  models/vad/silero_vad_ifless.onnx models/vad/silero_vad_16k.xml
```

## Vosk
- `models/vosk/vosk-model-en-us-0.22-lgraph` (streaming, in-process). Emits ALL-CAPS,
  no punctuation; Talkie lowercases and sentence-cases via `textproc`.
- Benchmark (2026-11-29): 5740 ms for a 7 s clip end-to-end, plus edge garbage
  ("the" prepended, phantom "john" tail). Not the default.

## Notes
- ALL-CAPS engines (Vosk, streaming Zipformer) are lowercased by Talkie so sentence
  capitalization applies. Parakeet/Moonshine/Whisper/Canary emit proper case+punctuation
  and are left as-is.
- sherpa-onnx STT runs on **CPU** — the prebuilt sherpa-onnx library has no
  Intel-NPU ASR path. `whisper-ov` is the exception: its OpenVINO GenAI binding
  runs on the NPU (`whisperov_device = NPU`). The VAD
  "Device" CPU/NPU option applies to **Silero VAD only**.
