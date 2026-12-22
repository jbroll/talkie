# Speech Models

Talkie has three in-process engines: **vosk** (Kaldi, streaming),
**sherpa-onnx** (auto-detects the model kind), and **whisper-ov** (OpenVINO
GenAI, CPU or NPU). The default is **sherpa-onnx** with parakeet-ctc.

Put models under `models/<engine>/`. For `sherpa-onnx`, drop **any** supported model
directory into `models/sherpa-onnx/` — they all appear together in the Settings →
Model dropdown, and the engine detects the kind automatically (`sherpa::detect_kind`).

Settings lists engines from `engine_registry` (`src/engine.tcl`) and models by
scanning `models/<engine>/`. A new engine appears after adding its registry entry,
its `stt::` dispatch case, and its `models/<dir>/` directory. A new model appears
after dropping its directory into the matching `models/<engine>/` folder.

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
the NPU; the default is the CPU. `whisper-large-v3-turbo-int8-ov` stays
available as a multilingual opt-in (NPU: ~2.2 s for 26 s audio; CPU ~8.5 s).

The Model dropdown lists whisper-ov models smallest-first with each
directory's on-disk size, e.g. `whisper-base.en-int8-ov (81 MB)`. The saved
config value stays a plain directory name.

### NPU compile cache

Loading a model on the NPU compiles it for the device: minutes for a large
Whisper (large-v3 compiles in ~2 min), freezing the UI while it runs. The
compiled graph is cached on disk so repeat loads take seconds (large-v3:
~17 s from cache; base.en: ~2 s). The cache lives at
`$XDG_CACHE_HOME/talkie/ov` (default `~/.cache/talkie/ov`), configured via
`ov_cache_dir`, and is per-device (NPU/CPU compiles cache separately). All
nine shipped models compile to ~13 GB; the cache is safe to delete at any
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
