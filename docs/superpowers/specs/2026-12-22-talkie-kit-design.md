# Talkie as one Tcl kit

## Goal

One executable file, `talkie-<version>-x86_64`, that a person downloads, marks
executable and runs on an ordinary Linux desktop, without installing Tcl,
Python, OpenVINO or whisper.cpp. Whisper on the CPU works after one model
download, which Talkie does itself.

## Scope

In the kit: Tcl 9.1 and Tk, Thread, tcllib `json`, the `jbr` modules Talkie
uses, TkX, Talkie, all bindings, PortAudio, whisper.cpp (CPU and Vulkan),
OpenVINO 2026.4.1 (CPU and NPU plugins), libvosk, sherpa-onnx, onnxruntime, the
Silero 16 kHz model, and the license text of each.

Not in the kit: speech models, OpenVINO's NPU compiler (150 MB; the NPU driver
has its own) and Intel GPU plugin (whisper.cpp covers GPUs through Vulkan),
graphics and NPU drivers. No CUDA, Python or PyTorch.

Non-goals: other processors than x86-64, musl systems, self-update, desktop menu
entry.

## Data model

| What | Where |
|---|---|
| Unpacked kit | `${XDG_CACHE_HOME:-~/.cache}/talkie/kit-<id>/` |
| Downloaded models | `${XDG_DATA_HOME:-~/.local/share}/talkie/models/<engine dir>/` |
| Settings, state, log | unchanged |

`<id>` is a hash of the kit's contents, written into the kit at build time.
Inside the unpacked folder the layout is the repository's (`src/`, `tools/`,
`models/vad/`), plus `lib/` for shared libraries and script packages.

`src/models.tcl` owns model locations. `::models::root` is the repository's
`models/` in a checkout and the data folder in a kit. `$TALKIE_MODELS` overrides
both. The Silero model is always read from the installation, not from this root.

The download list is a table in `src/models.tcl`: engine, name, files, sizes,
SHA-256, and URLs pinned to a Hugging Face commit. First entries:

| Engine | Model | Size |
|---|---|---|
| `whisper-ov` | `whisper-base.en-int8-ov` (the kit's default) | 85 MB |
| `whisper-ov` | `whisper-tiny.en-int8-ov` | 49 MB |
| `whisper-cpp` | `ggml-parakeet-tdt-0.6b-v3-q8_0.bin` | 669 MB |
| `whisper-cpp` | `ggml-base.en.bin` | 148 MB |

## Behavior contract

- **Start.** The kit unpacks itself if its folder is missing, then runs Talkie
  from there with the kit's own Tcl. Unpacking goes to a temporary folder that is
  renamed into place, so an interrupted or simultaneous first start leaves no
  partial folder. A line on the terminal says it is unpacking.
- **Old versions.** After a successful start, other `kit-*` folders are removed
  unless a running process uses them.
- **About.** An About button beside Config opens a window with the version, the
  address `https://apps.rkroll.com/talkie/` as a link, `MIT License, Copyright (c)
  2024-2026 John Roll`, and a list of the included components. Choosing one shows
  its license text. In a checkout the version is `git describe` and the list has
  Talkie's own license only.
- **Web page.** `https://apps.rkroll.com/talkie/` holds the download, its size and
  SHA-256, requirements and setup. A `Public` card on the apps index links to it.
  Both follow `docs/style-guide.md` in the `rkroll.com` repository.
- **Commands.** `state`, `start`, `stop`, `toggle` and `--help` work as in
  `talkie.sh`. `--version` prints the version and `<id>`. `--check` prints, one per
  line, whether each engine loads, and the devices, microphones and `/dev/uinput`
  access found; it opens no window and exits 1 if an engine cannot load.
- **Defaults.** With no settings file, a kit uses `whisper-ov` on `CPU` with
  `whisper-base.en-int8-ov`, and Silero on `CPU`. A checkout keeps its defaults.
- **Libraries.** Each binding finds its libraries relative to itself
  (`$ORIGIN`). The kit does not set `LD_LIBRARY_PATH`, so programs it starts are
  unaffected.
- **Choosing a model.** Settings lists downloadable models after the installed
  ones, marked with a download icon. Choosing one downloads it, shows progress in
  a row under the partial-text line, `Downloading <name>, 9 of 85 MB` beside a
  Cancel button, and then loads it. A download never writes to the partial-text
  line, which holds dictation.
- **First start.** If the configured model is absent but downloadable, the window
  names it and its size and offers a button with the download icon. Nothing is downloaded
  without that click.
- **Download.** Runs `curl`, or `wget` when there is no `curl`, writing to
  `<name>.part`; the model gets its real name only after every size and SHA-256
  matches. Quitting stops the download.

## Failure contract

Every failure appears in the window, or on `stderr` when there is no window. No
failure selects another engine, model, device or microphone.

| Failure | Result |
|---|---|
| glibc older than 2.28 | the system's loader reports it; the README states the requirement |
| No display | `Talkie needs an X display`, exit 1 |
| Cache folder not writable, disk full, or `noexec` | message naming the folder, exit 1 |
| No `curl` or `wget` | message naming both, and the folder and URL for a manual download |
| Download fails or checksum differs | message with the URL and reason; `.part` removed; choosing the model again retries |
| Engine library cannot load | message with the loader's text |

## Binding constraints

- glibc 2.28 floor, set by OpenVINO's `manylinux_2_28` libraries. Everything we
  compile is built in an AlmaLinux 8 container with `gcc-toolset-14`, whose newer
  libstdc++ parts link statically. No kit file may need more than `GLIBC_2.28` or
  `GLIBCXX_3.4.25`; the build fails if one does.
- Required from the system: glibc, libstdc++, libasound, libX11, libXft,
  libXext, libXrender, fontconfig, freetype, zlib. Tk is built without libXss,
  which AlmaLinux 10 no longer packages; only `tk inactive` needs it. Sound servers work through ALSA's
  `default` device.
- Kit size: under 90 MB. Measured zipped sizes: OpenVINO CPU 32, NPU plugin 4,
  whisper.cpp 20, sherpa-onnx 10, Vosk 7, Tcl and Tk 3.
- Sources are pinned by commit or checksum in one file. The build uses the network
  only to fetch them, and needs `podman`, not root.
- Talkie from a checkout must keep working as it does now.
- No fallbacks. Tcl house style. Land with `land kit`.

## Testing

- kit file exceeds a symbol version → build fails, naming the file
- first start unpacks; second start does not
- interrupted unpack → next start succeeds
- two simultaneous first starts → both run
- folder of a running kit is not removed
- unwritable cache folder → message, exit 1
- `--check` on a clean AlmaLinux 8 to 10, Amazon Linux 2023, Arch, Debian 12
  and 13, Fedora 43 and 44, openSUSE Leap 15.6 and 16.0 and Tumbleweed, Ubuntu
  20.04 to 26.04, and Void container → every engine loads
- same transcript from a sample recording in the kit and in the checkout
- models root: checkout, kit, `$TALKIE_MODELS`
- download: success, wrong checksum, HTTP 404, interrupted, no `curl` or `wget`
  (local HTTP server; no test uses the internet)
- laptop: NPU from the kit without the bundled compiler
- NVIDIA machine: both GPUs from the kit
- existing suite from a checkout
