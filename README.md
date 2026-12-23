<h1 style="display: flex; align-items: center;"><img src="icon.svg" alt="Talkie Icon" width="64" height="64" style="margin-right: 15px;"/> Talkie - Voice-to-keyboard for Linux</h1>

Real-time speech-to-text transcription with keyboard simulation for Linux.

## Description
<img src="screenshot.png" alt="Talkie Desktop UI" align="right" width="40%"/>

Talkie is a speech recognition application that transcribes audio input and simulates keyboard events to inject text into the active window. It runs continuously in the background with a Tk-based control interface.

The application monitors microphone input, performs voice activity detection, transcribes speech using configurable recognition engines, applies light text processing (spacing, voice-command macros, sentence capitalization), and types the results via the Linux uinput subsystem.
<br clear="right"/>

## Features

- Real-time audio transcription
- Multiple speech recognition engines:
  - **Vosk** (Kaldi, streaming, in-process)
  - **sherpa-onnx** (in-process) — one engine that auto-detects the model kind and runs streaming Zipformer, offline Parakeet (TDT & CTC), Moonshine, Whisper, SenseVoice, and NVIDIA Canary
  - **whisper-ov** (in-process) — OpenVINO GenAI WhisperPipeline on CPU or NPU; batch transcription of OpenVINO IR Whisper models (default model `whisper-base.en-int8-ov`)
  - **whisper-cpp** (in-process) — whisper.cpp on the CPU or any NVIDIA, AMD or Intel GPU with a Vulkan driver; runs Parakeet and Whisper models (default model Parakeet TDT 0.6B v3)

  All engines run in-process (critcl); there is no external/Python engine.
- Voice activity detection: energy threshold or **Silero VAD** (OpenVINO)
- Capability-aware endpointing: streaming sherpa-onnx models finalize on their own end-of-utterance signal; Vosk and batch models finalize on VAD-silence or partial-stability
- Utterance-level confidence filtering
- Keyboard event simulation via uinput
- Voice command macro system (punctuation, symbols, formatting)
- Guide pane: a free-form text pane under the partial-text line; right-click sends the cursor's line or the selection to the last window you worked in
- External control via file-based IPC
- Persistent JSON configuration with XDG support
- Single-instance enforcement (TCP socket on port 47823)
- Feedback logging for STT analysis
- Automatic audio stream health monitoring and recovery

> **Note:** An earlier GEC/homophone pipeline (grammar/punctuation/homophone correction via OpenVINO) was removed — the experiments were not reliable. Modern engines (Parakeet, Moonshine, Whisper, Canary) emit their own punctuation and casing.

## Architecture

```
src/
├── talkie.tcl          # Main application entry point
├── talkie.sh           # Startup script (library paths, CLI)
├── config.tcl          # Configuration management
├── config_json.tcl     # Safe JSON encode/decode shared by configuration writers
├── engine.tcl          # Audio capture + speech processing workers, engine registry
├── stt.tcl             # Common stt:: engine dispatch (in-process critcl engines)
├── finalization.tcl    # engine::should_finalize (self-endpoint vs partial-stability)
├── input_device.tcl    # Finds the configured microphone among PortAudio devices
├── audio.tcl           # Result display, transcription state, device enumeration
├── models.tcl          # Where models are on disk, and the list of ones to download
├── download.tcl        # Fetches a model with curl or wget and checks it
├── commands.tcl        # Command line and self-check
├── worker.tcl          # Reusable worker thread abstraction
├── output.tcl          # Post-processing (filters, textproc) + uinput typing
├── textproc.tcl        # Macro-based text preprocessing and voice commands
├── ui-layout.tcl       # Tk interface
├── about.tcl           # About window: version, website, licenses
├── phrases.tcl         # Guide pane: free-form text with right-click Send to the last active window
├── feedback.tcl        # Feedback logging
├── vad_silero.tcl      # Silero VAD (OpenVINO) with resampling
├── pa/                 # PortAudio critcl bindings
├── audio/              # Audio energy calculation critcl bindings
├── common/             # recognizer.h, the C++ layer shared by the speech bindings
├── vosk/               # Vosk critcl bindings
├── sherpa/             # sherpa-onnx critcl bindings (online + offline recognizers)
├── ov/                 # OpenVINO critcl bindings (whisper-ov and Silero VAD)
├── whispercpp/         # whisper.cpp critcl bindings (Whisper and Parakeet, CPU or Vulkan GPU)
├── uinput/             # uinput critcl bindings
└── tests/              # Test suite (tcltest)
```

### Threading Architecture

Audio processing is fully decoupled from the main thread through a multi-worker architecture:

```
┌─────────────────────────────────────────────────────────────────┐
│                        Main Thread                               │
│  ┌──────────────────────┐  ┌─────────────────────────────────┐  │
│  │   Tk GUI (5Hz)        │  │   Result Display                │  │
│  │   - Controls          │  │   - final_text(), partial_text()│  │
│  │   - Audio / VAD level  │  │   - Timing info display         │  │
│  └──────────────────────┘  └─────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
        ▲                                ▲
        │ thread::send -async            │ thread::send -async
        │ (UI updates)                   │ (display notifications)
┌───────┴───────────────┐  ┌─────────────┴───────────────────────┐
│   Audio Worker         │  │        Processing Worker            │
│  ┌─────────────────┐  │  │  ┌───────────────────────────────┐  │
│  │ PortAudio        │──┼──┼─▶│ VAD (energy or Silero)         │  │
│  │ Callbacks (40Hz) │  │  │  │ STT (vosk / sherpa-onnx / ...) │  │
│  └─────────────────┘  │  │  │ finalization decision          │  │
└───────────────────────┘  │  └───────────────┬───────────────┘  │
                           └──────────────────┼───────────────────┘
                                              │ thread::send -async
                                              ▼
                              ┌─────────────────────────────────┐
                              │        Output Worker            │
                              │  killword + confidence filter,  │
                              │  textproc, then uinput typing   │
                              └─────────────────────────────────┘

Pipeline: Audio → Processing → Output   (Output also notifies Main for display)
```

**Data Flow:**
1. **Audio Worker**: PortAudio delivers ~25ms chunks, queues to Processing (never blocks). Stale chunks (>500ms old) are dropped to prevent backlog after suspend/idle.
2. **Processing Worker**: VAD (energy threshold or Silero) + speech recognition. For `self`-endpoint models (streaming sherpa-onnx) it finalizes on the recognizer's endpoint; for `external` ones (Vosk, whisper-ov, whisper-cpp, offline sherpa-onnx) it uses `engine::should_finalize` (energy-silence OR partial-stability).
3. **Output Worker**: killword + utterance-level confidence filtering, `textproc` (spacing/voice-commands/capitalization), then uinput typing. Lowercases ALL-CAPS recognizer output so sentence-casing applies (Parakeet/Moonshine/Whisper/Canary already emit proper case).
4. **Main Thread**: GUI updates throttled to 5Hz.

A model loads on the processing worker while the window keeps working. `engine::initialize` starts the load and returns, and the worker calls `engine::loaded` when it ends. The audio worker starts only then. A load cannot be interrupted, so a change of engine, model or device during one is applied when it finishes. Start and Stop during a load are remembered in the state file.

### Engine abstraction

The common contract lives in `src/stt.tcl` (`stt::` namespace): `create`, `process` → `{partial endpoint}`, `final` → `{text confidence}`, `reset`, `destroy`. Each engine's create command returns a recognizer handle, a Tcl command with `process <pcm>`, `final-result`, `reset` and `close`. `process` takes 16-bit mono PCM. `stt::process` and `stt::final` return the handle's dicts unchanged. An engine's package loads when the engine is selected, and `ov` also loads when Silero VAD is selected. Engines are declared in `engine_registry` (`engine.tcl`) with per-engine `endpointing` and `emits_partials`.

The `sherpa-onnx` engine inspects the selected model directory (`sherpa::detect_kind`) and dispatches to the right recognizer:

| Detected kind | Example model | Endpointing |
|---|---|---|
| online-transducer | streaming Zipformer | self (streaming, partials) |
| offline-transducer | Parakeet TDT 0.6B | external (batch) |
| offline-ctc | Parakeet CTC 110M | external (batch) |
| moonshine | Moonshine tiny.en | external (batch) |
| whisper | whisper tiny.en | external (batch) |
| sense-voice | SenseVoice | external (batch) |
| canary | NVIDIA Canary 180M | external (batch) |

Batch (offline) recognizers buffer the utterance's audio during `process` and decode once in `final-result`.

### Speech bindings

`ov`, `sherpa` and `vosk` share `src/common/recognizer.h`. It creates the handle's Tcl command, dispatches its subcommands, parses options, builds the result dicts and returns C++ exceptions from the speech libraries as Tcl errors. An engine subclasses `Recognizer`, or `BatchRecognizer` when it decodes once at the end.

Every handle follows these rules:
- `process` with fewer than 2 bytes adds no audio.
- `final-result` clears the utterance. A failed decode in a batch or streaming sherpa-onnx model also drops it.
- `confidence` is 100 when the engine gives none.
- `close` deletes the command and frees the model.

Vosk can finish an utterance inside `process`. The binding keeps that text and joins it into later partials and the final text. The final confidence is the highest of the joined parts.

Whisper and Silero VAD use one OpenVINO version, which `ov` finds through `DT_RPATH`. `DT_RUNPATH` does not work, because the OpenVINO libraries load each other and it does not apply to those loads. Only the NPU and GPU drivers need `LD_LIBRARY_PATH`, which `talkie.sh` sets.

whisper.cpp's CPU and Vulkan backends are separate files beside `libggml.so`. `whispercpp` loads them from that folder and whisper.cpp picks the CPU build that suits the processor, so one set of files serves every x86-64 machine and starts without Vulkan installed. whisper.cpp itself runs on the CPU when it cannot open a GPU, so the binding opens the GPU first and reports an error if that fails. It also decodes two silent clips while loading, because GPU drivers compile shaders on first use.

Whisper writes text for noise. The binding drops labels such as `[BLANK_AUDIO]` and `(wind blowing)`, but an invented "you" looks the same as a spoken one. whisper.cpp's no-speech score was 0 for silence and speech alike, so it is not used. Parakeet rarely does this.

### Engine and model selection

Selection is engine-first: Settings → Speech Engine picks the engine, and the Model dropdown lists only that engine's directories (`models/vosk`, `models/sherpa-onnx`, `models/whisper-ov`) or, for `whisper-cpp`, the `.bin` files in `models/whisper-cpp`. The model must match the engine's expected layout — a sherpa model under `models/whisper-ov/` will not load, and vice versa. A missing or unloadable model is shown as an error in the window, and another engine can be picked in Settings. A missing model that Talkie can [download](#speech-engine-models) is offered with a Download button instead.

Within `sherpa-onnx`, behavior is model-driven: the engine inspects the directory and dispatches per the table above (streaming models self-endpoint with live partials; offline models finalize on VAD-silence or partial-stability). `whisper-ov` accepts OpenVINO IR Whisper directories (detected by `openvino_encoder_model.xml`); other GenAI model types are not supported by its binding.

## Dependencies

### System Requirements
- Linux kernel with uinput support
- Tcl/Tk 9 (see `MEMORY`/CLAUDE notes for the specific toolchain)
- PortAudio
- User must be a member of the `input` group for uinput access

### Speech libraries
The build needs all four.
- `sherpa` links `libsherpa-onnx-c-api.so` and `libonnxruntime.so` from a sherpa-onnx release. `tools/install-sherpa-onnx-lib.sh <url>` installs them and their headers in `~/.local`.
- `vosk` links `libvosk.so` from the Vosk Python wheel, in `~/.local/lib`, and needs `vosk_api.h` in `~/.local/include`, see [src/vosk/VOSK_LIBRARY_EXTRACTION.md](src/vosk/VOSK_LIBRARY_EXTRACTION.md)
- `ov` links the OpenVINO 2026.4 core, C API and GenAI libraries from the pip wheels in `~/pkg/ov-genai-venv`, and needs the OpenVINO GenAI headers, see [MODELS.md](MODELS.md#whisper-ov-openvino-genai-in-process).
- `whispercpp` links whisper.cpp from `~/.local/lib/whisper.cpp`. `tools/install-whisper-cpp-lib.sh` builds and installs it there. That build needs `git`, `cmake`, a C++ compiler, `glslc` (shaderc), and the Vulkan and SPIR-V headers.

An Intel NPU is optional. The energy threshold needs no model; Silero VAD needs the one in [MODELS.md](MODELS.md#silero-vad).

### Tcl Packages
- Tk, Thread, json
- jbr::unix, jbr::filewatch, jbr::pipe (used by textproc)
- jbr::layout, jbr::layoutoption, jbr::layoutdialog, jbr::layoutoptmenu (the GUI)
- pa, audio, uinput, vosk, sherpa, ov, whispercpp (critcl)
- TkX (critcl, from `jbr.tcl`), optional. The guide pane uses it to find and raise the target window.

### Speech Engine Models
Place under the `models/` directory, or set `TALKIE_MODELS` to another folder laid out the same way. The Silero VAD model is always read from `models/vad/` in the installation.
- **Vosk**: `models/vosk/vosk-model-en-us-0.22-lgraph`
- **sherpa-onnx**: `models/sherpa-onnx/<any supported model>` — all sherpa models (streaming, Parakeet, Moonshine, Whisper, SenseVoice, Canary) live here and appear together in the Model dropdown; the engine auto-detects the kind. See [MODELS.md](MODELS.md).
- **whisper-cpp**: `models/whisper-cpp/<model>.bin`

Talkie can download these itself:

| Engine | Model | Size |
|---|---|---|
| `whisper-ov` | `whisper-base.en-int8-ov` | 85 MB |
| `whisper-ov` | `whisper-tiny.en-int8-ov` | 49 MB |
| `whisper-cpp` | `ggml-parakeet-tdt-0.6b-v3-q8_0.bin` | 669 MB |
| `whisper-cpp` | `ggml-base.en.bin` | 148 MB |

Settings lists them after the installed models, marked `(download, 85 MB)`. Choosing one downloads it, shows the progress in a row under the partial-text line, and then loads it. If the model in the settings is missing and is one of these, the window offers it with a Download button. Nothing is downloaded before you click. Cancel or Quit stops a download and removes its files.

Downloads need `curl`, or `wget` when there is no `curl`, and `sha256sum`. The files come from Hugging Face, from fixed versions listed in `src/models.tcl` with their SHA-256. A model appears under its own name only when every file matches; before that it is `<name>.part`. A failed download shows the address and the reason, and choosing the model again retries. The models go to the folder given by `TALKIE_MODELS`, else to `models/` in a checkout, or `~/.local/share/talkie/models/` (`$XDG_DATA_HOME/talkie/models/`) for a kit.

### Data Files
- `talkie.map` — voice command macro definitions

## Installation

### 1. Install the speech libraries
Install the [speech libraries](#speech-libraries). For sherpa-onnx:
```bash
# Find the latest linux-x64-shared release at
# https://github.com/k2-fsa/sherpa-onnx/releases and pass its URL:
tools/install-sherpa-onnx-lib.sh <sherpa-onnx-...-linux-x64-shared.tar.bz2 URL>
```
For whisper.cpp:
```bash
tools/install-whisper-cpp-lib.sh
```

### 2. Build critcl Bindings
```bash
cd src
make build
```
This compiles the `pa`, `audio`, `uinput`, `ov`, `sherpa`, `vosk` and `whispercpp` packages. The built packages are not in git: after updating the source, run `make build` again and restart Talkie.

### 3. Configure uinput Access
```bash
sudo modprobe uinput
echo "uinput" | sudo tee /etc/modules-load.d/uinput.conf   # optional, persist
sudo usermod -a -G input $USER                              # then log out/in
```

### 4. Download Speech Models
Settings can [download](#speech-engine-models) four models for `whisper-ov` and `whisper-cpp`. For the others see [MODELS.md](MODELS.md). Example (a fast, high-quality English offline model):
```bash
tools/install-parakeet-model.sh   # Parakeet TDT 0.6B into models/sherpa-onnx/
```

### 5. Install TkX (optional, for the guide pane's Send)
```bash
make -C ~/src/jbr.tcl/tkx install   # builds TkX and copies it to ~/lib/TkX
```
`~/lib` is on the default `auto_path` of a Tcl installed under `~`, so Talkie needs no path setting. Without TkX the guide pane still copies to the clipboard.

## Usage

### Starting the Application
```bash
cd src
./talkie.sh
```
The GUI window appears. Only one instance runs at a time; additional launches raise the existing window. The startup script configures library paths and pins to P-cores on Intel hybrid CPUs.

### Loading a model
The status box shows `Loading` and the partial-text line shows the model and the seconds so far. The first start of a model on a GPU or NPU takes longer, because the driver compiles it: seconds on a GPU, minutes for a large Whisper on the NPU. Pressing Start during a load makes Talkie listen as soon as the model is ready.

### Main window meters
`Audio` is the live input level; the next readout follows the configured silence detector — `Thr: 25.00` for the energy threshold, `VAD: 0.832` for Silero (dashes until its first inference). It turns green while speech is detected. `Buf` is audio-worker health (`OK` normally). A red `STORM` lamp means one segment has stayed active longer than `vad_storm_seconds` (the VAD is stuck on); it clears when the segment ends. Each result line shows confidence and utterance duration — `(95) [2.3s]: hello there` — and the log mirrors it as `FINAL: (95) (2.3s) hello there`.

### About window
About, beside Config, shows the version, the website as a link and the license. Below them it lists the included components; choose one to read its license. A checkout lists Talkie's own license only. Clicking the link runs `xdg-open`; if that fails, the window says why, and the address can be selected and copied.

### Guide pane
A free-form text pane sits below the partial-text line. Every edit saves to `~/.talkie.conf`, one list element per line. Ctrl-Z undoes edits.

Left-click a line to put the cursor on it, then right-click anywhere in the pane to send that line. When text is selected, right-click sends the selection instead. Trailing newlines are never sent, so the text waits in the target for you to press Return. Send happens when the right button is released. Send always copies the text to the clipboard. When a target window is known, Send also raises that window and types the text.

The target is the last window you worked in that is not Talkie. Talkie's own windows, including Settings and message boxes, are never the target. The `Target:` label above the pane shows it:

- `Target: <title>`: the window Send will use.
- `Target: none`: no target yet. Send only copies.
- `Target: none (TkX not loaded)`: TkX is missing. Send only copies.
- `Target: <title> (not raised)`: the window manager did not activate the target within 500 ms. Nothing was typed.

Only US-layout ASCII, Tab and newline are typed, so the clipboard holds the exact copy. Tab is sent as a Tab keypress: a shell prompt runs completion, a form moves focus, and only an editor inserts a tab.

With focus-follows-mouse, the pointer is still over Talkie after Send. Keep it still until the text has been typed: moving it inside Talkie takes focus back, and the rest of the text lands in the guide pane.

Send needs TkX. See step 5 under Installation.

### Command-Line Interface
```bash
./talkie.sh start       # Enable transcription (and mute audio if slim available)
./talkie.sh stop        # Disable transcription (and unmute audio)
./talkie.sh toggle      # Toggle transcription state
./talkie.sh state       # Display current state as JSON
./talkie.sh --help      # Show help
```
The kit file takes the same commands, such as `talkie-<version>-x86_64 toggle`, and two more. From a checkout, use `./talkie.tcl` for these:
```bash
talkie-<version>-x86_64 --version   # The version, and the kit's id
talkie-<version>-x86_64 --check     # Load every engine, and list devices, microphones and /dev/uinput access
```
`--check` opens no window. It exits 1 if an engine cannot load.

With no settings file, a kit starts with `whisper-ov` and Silero, both on the CPU.

### External Control
```bash
echo '{"transcribing": true}'  > ~/.talkie   # Start
echo '{"transcribing": false}' > ~/.talkie   # Stop
```
The application monitors this file and updates state within 500ms.

### Voice Commands
During transcription, speak these commands to insert punctuation and symbols. Defined in `talkie.map`, processed by `textproc.tcl`. Periods emitted by the voice model itself (e.g. one per pause) are stripped before macros run — except decimal points with digits on both sides (`3.14`, `1.2.3` survive) — so dictated "period" still types `.` while model pause-periods do not.

**Sentence endings** (end of utterance only): "period" → `.`, "question mark" → `?`, "exclamation mark"/"exclamation point" → `!`

**Line breaks** (end of utterance only): "new line"/"newline" → `\n`, "new paragraph" → `\n\n`

**Mid-sentence**: "comma" → `,`, "colon" → `:`, "semicolon" → `;`, "ellipsis" → `...`

**Connectors** (no surrounding space): "hyphen"/"dash" → `-`, "apostrophe" → `'`

**Quotes/brackets**: "open/close quote" → `"`, "open/close paren" → `(` `)`

**Symbols**: "at sign" `@`, "hashtag"/"pound sign" `#`, "dollar sign" `$`, "asterisk" `*`, "slash" `/`, "underscore" `_`, "ampersand" `&`, "percent" `%`, "plus sign" `+`, "equals" `=`, "less than" `<`, "greater than" `>`

## Configuration

Configuration file: `$XDG_CONFIG_HOME/talkie.conf` or `~/.talkie.conf` (JSON, auto-saved on change).

### Selected Settings
```json
{
    "speech_engine": "sherpa-onnx",
    "sherpa_modelfile": "sherpa-onnx-moonshine-tiny-en-int8",
    "sherpa_num_threads": 4,
    "vosk_modelfile": "vosk-model-en-us-0.22-lgraph",
    "input_device": "default",
    "vad_engine": "threshold",
    "vad_device": "CPU",
    "vad_threshold": 0.5,
    "vad_end_threshold": 0.35,
    "audio_threshold": 25.0,
    "silence_seconds": 0.3,
    "partial_stable_seconds": 0.6,
    "min_duration": 0.30,
    "lookback_seconds": 0.5,
    "spike_suppression_seconds": 0.3,
    "confidence_threshold": 100,
    "typing_delay_ms": 5
}
```

### Key Parameters

- **speech_engine**: `"vosk"`, `"sherpa-onnx"`, `"whisper-ov"`, or `"whisper-cpp"`.
- **sherpa_modelfile**: model directory under `models/sherpa-onnx/`; the kind (streaming/offline/CTC/whisper/...) is auto-detected.
- **sherpa_num_threads**: CPU threads for sherpa inference (default 4). Strongly affects offline decode latency on multi-core machines.
- **whisperov_modelfile** / **whisperov_device**: whisper-ov model directory (default `whisper-base.en-int8-ov`) and `CPU`/`NPU` device.
- **whispercpp_modelfile** / **whispercpp_device** / **whispercpp_num_threads**: model file under `models/whisper-cpp/`, `CPU` (default) or the name of a GPU as listed in Settings; `GPU` means the first one. A GPU needs its Vulkan driver installed, and CPU threads (default 4). The first start of a model on a GPU can take 5 to 20 seconds while the driver prepares it; later starts take about 1 to 2.
- **ov_cache_dir**: OpenVINO compiled-model cache (default `~/.cache/talkie/ov`); makes repeat NPU loads seconds instead of minutes. Warm with `tools/precompile-whisper.tcl`.
- **vad_engine**: `"threshold"` (energy) or `"silero"`. **vad_device**: `CPU`/`NPU` (Silero only). **vad_threshold** / **vad_end_threshold**: Silero Schmitt-trigger thresholds.
- **vad_storm_seconds**: a segment active longer than this (default 30s) lights the red STORM lamp in the meter row and logs `VAD-STORM` once; clearing on segment end. VAD decisions are otherwise logged on state change only (see `~/.talkie.log`).
- **audio_threshold**: energy-VAD threshold. **silence_seconds**: silence before finalizing. **partial_stable_seconds**: finalize a segment when a non-empty partial stays unchanged this long (external-endpoint engines; `<= 0` disables).
- **confidence_threshold**: utterance-level confidence filter (Vosk provides it; models without confidence pass through).
- **lookback_seconds**, **spike_suppression_seconds**, **min_duration**, **typing_delay_ms**: as named.

All parameters can be adjusted via the GUI or by editing the config file. Changes take effect immediately via variable traces; engine and model changes hot-swap without restarting.

## Feedback Logging

Talkie logs to `~/.config/talkie/feedback.jsonl` (JSON Lines) for analysis.

| Type | Description | Fields |
|------|-------------|--------|
| `inject` | Text sent to uinput | `text` |

## Performance

### Audio Processing
- **Sample Rate**: device rate (e.g. 44.1kHz), resampled as needed
- **Chunk Size**: ~25ms; **Callback Rate**: 40Hz on the audio worker
- **VAD**: energy threshold or Silero (with Schmitt-trigger hysteresis)
- **Lookback**: configurable pre-speech buffering (default 0.5s)
- **Backlog protection**: stale chunks (>500ms) dropped to recover from suspend/idle

### STT latency (indicative, on a fast multi-core CPU, int8 models)
- **Streaming Zipformer**: real-time partials, no post-speech wait.
- **Moonshine tiny.en**: ~0.18s to decode a ~7s utterance (RTF ~0.03); excellent English quality.
- **Parakeet TDT 0.6B**: ~0.6s for a ~7s utterance at 4 threads (RTF ~0.09); highest English accuracy.
- **whisper-ov base.en on NPU**: ~0.38s for a ~7s utterance, ~0.56s for 26s; multilingual turbo-int8 opt-in ~2.2s for 26s.
- Offline decode scales with utterance length and `sherpa_num_threads`.

## Development

### Building
```bash
cd src && make build       # all critcl packages
make -C src/ov test        # ov binding tests (needs OpenVINO + the Silero model)
cd src/sherpa && make test # sherpa binding tests (needs the C lib + models)
tclsh src/vosk/tests/vosk.test   # Vosk binding tests (needs libvosk + model)
make -C src/whispercpp test      # whisper.cpp binding tests (needs its library + both models in MODELS.md)
cd src/tests && tclsh all_tests.tcl
cd src/tests && ./run-tests.sh --no-npu   # same suite under its own Xvfb, so the Tk tests run headless
```

### Landing
Work reaches `main` through `land <branch>` from org-hooks. This repo has no commit hooks; the `land-ungated` file in the root says so and lets `land` proceed.

### Adding a Speech Engine
1. Add an entry to `engine_registry` in `src/engine.tcl`.
2. Add a critcl package under `src/`, compiled as C++17. Its create command passes a `Recognizer` subclass to `recognizer_command`. Do not use `critcl::cproc` with a `Tcl_Obj*` return type: it crashes on Tcl 9.
3. Add the package to `src/Makefile`, and its `lib` directory to `auto_path` in `::processing::worker::init` in `src/engine.tcl`.
4. Add a `stt::create` branch in `src/stt.tcl`.

### Adding a sherpa-onnx model type
In `src/sherpa/`:
1. Add a `detect_kind` name marker in `sherpa_procs.tcl`.
2. Add an entry to `sherpa::offline_files` in `sherpa_procs.tcl`: each config field, then its file patterns in order of preference.
3. Add any new field to the `offline_fields` table in `sherpa.tcl`. A default goes in `SherpaCreateOfflineCmd`.

`sherpa::load_auto` passes the files it finds to `sherpa::create_offline`.

### Adding Voice Commands
Edit `talkie.map`:
```
"spoken phrase"   "output"   [attachment]
```
Attachment: `<` (attach left), `>` (attach right), `<>` (both), omit for normal spacing. Append `$` to match end-of-utterance only.

## Troubleshooting

### uinput Permission Denied / Not Found
Verify `input` group membership (`groups | grep input`) after logout/in, and load the module (`sudo modprobe uinput`). On Void Linux: `make fix-uinput` (temporary) or `make install-uinput-service` (permanent).

### Audio Device Errors
List devices and update the config: `pactl list sources short` (PulseAudio).

### Speech Engine Model Not Found
Verify the model directory in the config matches an actual directory under `models/`. A failed engine no longer crashes startup — the GUI comes up with a warning so you can pick a working engine in Settings.

### Guide pane Send raises the target but types nothing
The label shows `(not raised)`. The installed TkX is older than this Talkie and its activation request is one xfwm4 raises without focusing when focus follows the mouse. Rebuild it with `make -C ~/src/jbr.tcl/tkx install` and restart Talkie.

### Which engines can use the NPU?
`sherpa-onnx` and `vosk` run on the CPU: the prebuilt sherpa-onnx library exposes CPU/CUDA/CoreML, not an Intel-NPU ASR path. `whisper-ov` can run on the NPU (`whisperov_device = NPU`). `whisper-cpp` runs on the CPU or a GPU. Silero VAD runs on the CPU or the NPU (`vad_device`). If the selected engine, model or device cannot start, Talkie shows the error in the window and stays Idle; it does not switch to another one. Press Start to try again.

## License

[MIT](LICENSE)

## Author

john@rkroll.com
