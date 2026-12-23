# Development

## Running from a checkout

1. Install the [speech libraries](../README.md#speech-libraries). For sherpa-onnx, pass the URL of a linux-x64-shared release from <https://github.com/k2-fsa/sherpa-onnx/releases>. For whisper.cpp, run the second script:
   ```bash
   tools/install-sherpa-onnx-lib.sh <sherpa-onnx-...-linux-x64-shared.tar.bz2 URL>
   tools/install-whisper-cpp-lib.sh
   ```
2. Build the bindings, then start Talkie:
   ```bash
   cd src
   make build
   ./talkie.sh
   ```
   The built packages are not in git: after updating the source, run `make build` again and restart Talkie.
3. Set up [`/dev/uinput` access](install.md#typing-devuinput).
4. Get [models](../MODELS.md).
5. Optional, for the guide pane's Send: `make -C ~/src/jbr.tcl/tkx install` builds TkX and copies it to `~/lib/TkX`, which is on the default `auto_path` of a Tcl installed under `~`.

## Building the kit

```bash
tools/kit/build.sh
```

It needs `podman`, not root, and writes `build/talkie-<git describe>-x86_64`. It packs the files git tracks, as they are in the working tree.

- Everything compiled is built in an AlmaLinux 8 container with `gcc-toolset-14` (`tools/kit/Containerfile`, image pinned by digest).
- Sources are listed in `tools/kit/sources.txt` with a commit or release and a SHA-256. They are fetched into `build/sources/`. `licenses/source-addresses` in the kit is made from that list. The network is used for the sources and for the container image. The compile steps run with `--network=none`.
- critcl is the `jbroll/critcl` fork, pinned there. Upstream lacks the Tk 9 fixes that TkX needs.
- The two `silero_vad_16k` files come from `models/vad/`, which git ignores. Make them first as [MODELS.md](../MODELS.md#silero-vad) describes.
- whisper.cpp is kept in `build/whisper.cpp-<hash of its inputs>`. A build with it takes about 2 minutes, without it about 17.

The build fails if:

- a file needs more than `GLIBC_2.28`, `GLIBCXX_3.4.25` or `CXXABI_1.3.11` (`check-symbols.sh`)
- a run path does not start with `$ORIGIN`, or a file outside the OpenVINO and sherpa-onnx libraries names a folder under `/home` (`check-paths.sh`)
- `glslc` lacks `GL_NV_cooperative_matrix2`
- the kit is over 90,000,000 bytes

## Testing

```bash
src/tests/run-tests.sh            # --no-npu on a machine without one
make -C src/ov test               # OpenVINO binding, needs the Silero model
make -C src/sherpa test           # sherpa-onnx binding, needs its library and models
make -C src/whispercpp test       # whisper.cpp binding, needs its library and both models in MODELS.md
tclsh src/vosk/tests/vosk.test    # Vosk binding, needs libvosk and a model
tools/kit/tests/checks.test
tools/kit/tests/unpack.test
tools/kit/test-distros.sh build/talkie-<version>-x86_64
```

`run-tests.sh` is the suite for a checkout, run under its own Xvfb. The last three are for the kit and are run by hand after `build.sh`.

`test-distros.sh` runs the kit on every distribution in [install.md](install.md#what-was-tested), three containers at a time. In each it installs only the libraries listed there, runs `--check`, compares a transcription of `test_audio/voice-sample.wav` with the checkout's, and opens the window on a private Xvfb. An extra Debian 12 run plants `json` and `Thread` packages that fail when loaded. Add system names after the kit's path to run only those. It prints `PASS`, `FAIL`, or `SETUP-FAIL` when the packages did not install or the container or Xvfb did not start, and keeps logs in `build/distros/`.

It needs `podman`, `Xvfb`, `xwininfo`, `tclsh`, a built checkout, `build/kit/` from the kit's build, and these models under `models/`: `whisper-ov/whisper-base.en-int8-ov`, `whisper-cpp/ggml-base.en.bin`, `vosk/vosk-model-en-us-0.22-lgraph` and `sherpa-onnx/sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8`.

## Landing
Work reaches `main` through `land <branch>` from org-hooks. This repo has no commit hooks; the `land-ungated` file in the root says so and lets `land` proceed.

## Adding a speech engine
1. Add an entry to `engine_registry` in `src/engine.tcl`.
2. Add a critcl package under `src/`, compiled as C++17. Its create command passes a `Recognizer` subclass to `recognizer_command`. Do not use `critcl::cproc` with a `Tcl_Obj*` return type: it crashes on Tcl 9.
3. Add the package to `src/Makefile`, and its `lib` directory to `auto_path` in `::processing::worker::init` in `src/engine.tcl`.
4. Add a `stt::create` branch in `src/stt.tcl`.

## Adding a sherpa-onnx model type
In `src/sherpa/`:
1. Add a `detect_kind` name marker in `sherpa_procs.tcl`.
2. Add an entry to `sherpa::offline_files` in `sherpa_procs.tcl`: each config field, then its file patterns in order of preference.
3. Add any new field to the `offline_fields` table in `sherpa.tcl`. A default goes in `SherpaCreateOfflineCmd`.

`sherpa::load_auto` passes the files it finds to `sherpa::create_offline`.

## Kit design

- **glibc 2.28.** OpenVINO's libraries are built for `manylinux_2_28`, so that is the oldest system the kit can support. libstdc++ parts newer than AlmaLinux 8's are linked statically.
- **Unpacking.** The loader opens shared libraries from real files, and the bindings find theirs by relative paths. The kit unpacks to a temporary folder and renames it into place, so an interrupted first start leaves no partial folder.
- **Run paths.** Each binding finds its libraries through `$ORIGIN`, as `DT_RPATH`. `DT_RUNPATH` does not apply to the loads OpenVINO's libraries make of each other. The kit sets no `LD_LIBRARY_PATH`, so programs it starts are not affected.
- **Tk without libXss.** AlmaLinux 10 does not package it. Only `tk inactive` uses it.
- **No libvulkan.** The Vulkan loader belongs with the system's graphics drivers. Without it `whisper-cpp` runs on the CPU.
- **Parakeet 110M is included.** It is the smallest model that types nothing when nobody speaks, see [MODELS.md](../MODELS.md#small-models). A kit also looks for models in the user's data folder, and uses that copy when both have a model.
- **No NPU compiler.** It is 150 MB, the NPU driver has its own, and its loader needs a newer glibc than 2.28.
- **sherpa-onnx `no-tts`.** The other release contains espeak-ng, which is GPL.
