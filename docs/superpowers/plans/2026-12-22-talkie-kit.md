# Talkie Kit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `talkie-<version>-x86_64`, one file that runs Talkie on an ordinary Linux desktop with nothing else installed.

**Architecture:** A static Tcl 9.1 executable carries a zip of Talkie, its script packages and its shared libraries. On first start `main.tcl` in the zip unpacks everything to `~/.cache/talkie/kit-<id>/` in the repository's layout and runs Talkie from there, so existing paths and worker threads work unchanged. Everything compiled is built in an AlmaLinux 8 container.

**Tech Stack:** Tcl 9.1 `zipfs mkimg`, critcl 3.3.1, podman, OpenVINO 2026.4.1, whisper.cpp v1.9.6, tcltest.

**Spec:** `docs/superpowers/specs/2026-12-22-talkie-kit-design.md`

## Global Constraints

- Repo `/home/john/src/talkie`, branch `kit`. Land with `land kit` after the last task only. Never open a pull request.
- No kit file may need more than `GLIBC_2.28` or `GLIBCXX_3.4.25`.
- Kit under 90 MB. x86-64 and glibc only.
- A selected engine, model, device or microphone that fails is a visible error, never a switch to another.
- A checkout behaves as before: `cd src/tests && ./run-tests.sh` exits 0. It takes about 150 s, so run it in the background once per task and run single test files while working.
- Do not start `talkie.sh` or `talkie.tcl` against the user's session: they reach the running Talkie through port 47823. Test with `HOME`, `XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and `XDG_DATA_HOME` set to a temporary folder, under Xvfb, in a container or `unshare -rn` so the port is separate.
- Never write `~/.config/talkie.conf`, `~/.talkie` or `~/.talkie.log`.
- Build output goes to `build/` in the repo (gitignored). `/tmp` is small: no large files there.
- No `sleep` or polling loops in shell commands you run. Tests bound child processes with `timeout`.
- `critcl::cproc` never returns `Tcl_Obj*`. Comments default to none, one or two lines at most, why and not what.
- Docs change in the commit that changes the behavior.
- Commits end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`.

## Review Focus

- A home or cache path containing spaces or brackets: the kit unpacks and runs. (Task 2)
- The user clears `~/.cache` while Talkie is closed: the next start unpacks again. (Task 2)
- The kit is started through a symlink, or from another folder: it finds itself. (Task 2)
- A model download is cut off and Talkie restarts: the partial file is never listed as a model. (Task 5)
- A saved settings file names a model that is not in the kit's models folder: the window says so and offers the download if the table has it. (Task 5)

---

### Task 1: One place for model locations

**Files:**
- Create: `src/models.tcl`, `src/tests/models.test`
- Modify: `src/talkie.tcl` (`get_model_path`), `src/config.tcl` (`config_refresh_models`), `src/engine.tcl` (model paths and the Silero path)

**Model:** `sonnet`: several call sites, small change in each.

**Interfaces:**
- Produces: `::models::root` → absolute path. `$TALKIE_MODELS` if set and not empty, else `[data_home]/talkie/models` when `::kit_id` exists, else `<repo>/models`. `::models::path model_dir name` → `[file join [root] model_dir name]`. `::models::silero` → `<installation>/models/vad/silero_vad_16k.xml`, whatever the root is. `data_home` honors `XDG_DATA_HOME`, default `~/.local/share`.

- [ ] **Step 1:** Write `models.test` with tests `root-checkout`, `root-kit`, `root-kit-xdg`, `root-env-wins`, `root-env-empty-ignored`, `silero-ignores-root`, each asserting the exact path above.
- [ ] **Step 2:** Run `tclsh src/tests/models.test`. Expected: fails, no `models.tcl`.
- [ ] **Step 3:** Implement `src/models.tcl` and use it at every place that joins `models`. The processing worker receives the Silero path from the main thread instead of building it.
- [ ] **Step 4:** `git grep -nE 'file join .*models' -- src/*.tcl` shows only `src/models.tcl` and the two standalone `src/test_vad_*.tcl` scripts.
- [ ] **Step 5:** Full suite exits 0. Commit `refactor: keep model locations in one place`.

### Task 2: A kit that unpacks itself and opens Talkie's window

**Files:**
- Create: `tools/kit/Containerfile`, `tools/kit/sources.txt` (name, version or commit, URL, SHA-256), `tools/kit/build.sh` (host side), `tools/kit/build-in-container.sh`, `tools/kit/main.tcl`, `tools/kit/tests/unpack.test`
- Modify: `.gitignore` (`build/`), `src/talkie.tcl` and the workers in `src/engine.tcl` and `src/output.tcl` (package paths)

**Model:** `opus`: toolchain and startup design.

**Interfaces:**
- Consumes: `::kit_id` as Task 1 defines its use.
- Produces: `tools/kit/build.sh` → `build/talkie-<version>-x86_64`, where `<version>` is `git describe --always --dirty`. Environment variable `TALKIE_KIT_ID` set for the unpacked Talkie, and `::kit_id` set from it in `src/talkie.tcl` before anything is sourced. `::package_paths`, the list of script library folders, set once in `talkie.tcl` and passed to workers. Unpacked layout: `lib/` (`tk9.1`, `thread3.0.5`, `tcllib`, `jbr`, `TkX`, `native/`), `src/`, `tools/`, `models/vad/`.

- [ ] **Step 1:** `Containerfile` from `almalinux:8` with `gcc-toolset-14` and the X11, Xft, Xss, fontconfig and ALSA development packages. Build Tcl with `--disable-shared`, then Tk and Thread as shared libraries against its stubs. Tcl and Tk are pinned to commits `98f74013e2` and `21efe9a0a`.
- [ ] **Step 2:** Write `unpack.test`, run against a small kit whose payload is a script that prints its own folder: `first-start-unpacks`, `second-start-reuses` (folder mtime unchanged), `interrupted-unpack-recovers` (leftover temporary folder present), `two-starts-at-once`, `path-with-spaces-and-brackets`, `through-a-symlink`, `cache-cleared`, `running-kit-is-kept`, `old-kit-is-removed`, `unwritable-cache` (message names the folder, exit 1).
- [ ] **Step 3:** Implement `main.tcl`: unpack to `kit-<id>.<pid>`, `file rename` into place, treat an existing target as success, then `source` the unpacked `src/talkie.tcl` in the same process. A kit counts as running when `/proc/<pid>/maps` of a live process names a file inside its folder. The kit zip needs `tcl_library/`, copied from `//zipfs:/app/tcl_library` of the new tclsh, because `zipfs mkimg` replaces the zip attached to it.
- [ ] **Step 4:** Build `pa`, `audio` and `uinput` in the container, with PortAudio static and ALSA from the system.
- [ ] **Step 5:** In a `debian:12` container with Xvfb and the spec's system libraries, the kit opens a window titled `Talkie`. Without a display it prints `Talkie needs an X display` and exits 1.
- [ ] **Step 6:** `unpack.test` passes and the full suite exits 0. Commit `feat: build Talkie as one Tcl kit`.

### Task 3: Every engine in the kit

**Files:**
- Modify: `tools/kit/sources.txt`, `tools/kit/build-in-container.sh`, `src/{ov,vosk,sherpa,whispercpp}/*.tcl` (library folder and run path from the environment), `tools/install-whisper-cpp-lib.sh`
- Create: `tools/kit/check-symbols.sh`

**Model:** `opus`: four native libraries with different layouts.

**Interfaces:**
- Consumes: Task 2's `build.sh` and `lib/native/`.
- Produces: all engine packages load in the kit. Bindings read `TALKIE_NATIVE_LIBS` at build time. When set, headers and libraries come from there and the run path is `$ORIGIN`-relative to `lib/native/<library>`. `check-symbols.sh DIR` prints each file above the floor and exits 1.

- [ ] **Step 1:** Write `check-symbols.sh` and confirm it reports the laptop's `~/.local/lib/whisper.cpp` (`GLIBC_2.38`) and accepts the OpenVINO CPU plugin (`GLIBC_2.27`).
- [ ] **Step 2:** Fetch OpenVINO 2026.4.1 from its wheels, unpacked with `unzip`, keeping the core, C, IR frontend, CPU plugin, NPU plugin and compiler loader, TBB, hwloc, GenAI and tokenizers. If the compiler loader needs a newer glibc than the floor, leave it out and report what the NPU plugin does without it.
- [ ] **Step 3:** Build whisper.cpp v1.9.6 with the options in `tools/install-whisper-cpp-lib.sh`. Fetch the pinned libvosk and sherpa-onnx releases. AlmaLinux 8 has no `glslc` and its Vulkan headers are 1.3.283: build `glslc` from pinned shaderc and use pinned Khronos Vulkan and SPIR-V headers new enough for `VK_NV_cooperative_matrix2`, which stays on. Configure output must report coopmat2 support.
- [ ] **Step 4:** Collect each library's license text into `licenses/` in the kit.
- [ ] **Step 5:** `check-symbols.sh` passes on the unpacked kit, `readelf -d` shows no `/home` path in any file, and the kit is under 90 MB.
- [ ] **Step 6:** In a clean `debian:12` container, `whisper-ov`, `whisper-cpp`, `vosk` and `sherpa` each `package require` without error, and `whisper-ov` transcribes the sample recording used by `whisper_contract.test` with the same text as the checkout. Models are mounted read-only.
- [ ] **Step 7:** Full suite exits 0. Commit `feat: carry every speech engine in the kit`.

### Task 4: Commands, `--check` and the kit's defaults

**Files:**
- Create: `src/commands.tcl`, `src/tests/commands.test`
- Modify: `src/talkie.sh` (keep only the launch environment and use the shared commands), `src/config.tcl` (defaults), `tools/kit/main.tcl`

**Model:** `sonnet`

**Interfaces:**
- Consumes: `::kit_id`, `::models::root`, `whispercpp::devices`, `ov::devices`, `pa::list_devices`.
- Produces: `::commands::run argv` → exit code, or `""` when `argv` is not a command and the window should open.

- [ ] **Step 1:** Write `commands.test`: `state`, `start`, `stop` and `toggle` read and write `$HOME/.talkie` exactly as `talkie.sh` does now, including the `slim mute` calls when `slim` exists; `--version`; `--check` exits 0 with all engines and 1 with one package folder removed, naming it.
- [ ] **Step 2:** Implement. `--check` tests each engine in its own child process, so a crash in one library is reported as that engine's failure.
- [ ] **Step 3:** `config.tcl`: with `::kit_id` set and no settings file, `speech_engine whisper-ov`, `whisperov_device CPU`, `whisperov_modelfile whisper-base.en-int8-ov`, `vad_engine silero`, `vad_device CPU`. Test `kit-defaults` and `checkout-defaults-unchanged` in `config_defaults.test`.
- [ ] **Step 4:** Full suite exits 0. Commit `feat: command line and self-check for the kit`.

### Task 5: Download models from Settings

**Files:**
- Modify: `src/models.tcl`, `src/ui-layout.tcl`, `src/engine.tcl` (missing-model message), `src/tests/models.test`
- Create: `src/download.tcl`, `src/tests/download.test`

**Model:** `opus`: asynchronous work next to the model loader.

**Interfaces:**
- Consumes: `::models::path`, `::engine::restart`, `::audio::display_partial`, `::audio::display_error`.
- Produces: `::models::downloadable engine` → list of dicts `name size files`, each file a dict `path url size sha256`. `::download::start engine name done_script` and `::download::cancel`. One download at a time.

- [ ] **Step 1:** Write `download.test` against a local Tcl HTTP server: `file-model`, `folder-model`, `wrong-checksum`, `http-404`, `cancelled`, `no-downloader` (`PATH` without `curl` and `wget`; message has the folder and URL), `wget-only`, `partial-not-listed`.
- [ ] **Step 2:** Implement with `open |[list curl ...]` and `fileevent`, so the window keeps working. Hash with `sha256sum`. Take progress from the size of the `.part` file. Quit cancels.
- [ ] **Step 3:** Fill the table for the spec's four models. Revisions: `OpenVINO/whisper-base.en-int8-ov` `3b292a83752fbfcad0bd6384bcf71d0b1fc4fe74`, `OpenVINO/whisper-tiny.en-int8-ov` `5b32d1ceafd990018579cb0501ee0623865feb8f`, `ggml-org/parakeet-GGUF` `35156454d1a39de06863303dd209fd2bed6ee079`, `ggerganov/whisper.cpp` `5359861c739e955e79d9a303bcbc70fb988958b1`. Compute checksums from the files at those revisions.
- [ ] **Step 4:** Settings lists them after the installed models as `<name> (download, 84 MB)`. A missing configured model that is in the table shows its name, its size and a Download button. Tests: `settings-lists-downloads`, `missing-model-offers-download`, `missing-unknown-model-is-an-error`, `nothing-downloads-without-a-click`.
- [ ] **Step 5:** Full suite exits 0. Commit `feat: download models from Settings`.

### Task 6: About window

**Files:**
- Create: `src/about.tcl`, `src/tests/about.test`
- Modify: `src/ui-layout.tcl` (button beside Config), `src/talkie.tcl`

**Model:** `sonnet`

**Interfaces:**
- Consumes: `::kit_id`, the kit's `licenses/` folder, the version that `--version` prints (Task 4).
- Produces: `::about::show`, `::about::components` → sorted list of `{name path}`.

- [ ] **Step 1:** Write `about.test`: `components-checkout` (Talkie's `LICENSE` only), `components-kit` (every file under `licenses/`, folders flattened as `openvino/LICENSE`), `window-text` (version, address and copyright line as the spec gives them), `choosing-shows-license`, `link-opens-browser` (runs `xdg-open` with the address, stubbed), `no-xdg-open` (the address stays visible and can be selected and copied), `second-click-raises`.
- [ ] **Step 2:** Implement with the jbr layout DSL as the Config dialog does.
- [ ] **Step 3:** Full suite exits 0. README names the window. Commit `feat: About window`.

### Task 7: Test on several systems and document

**Files:**
- Create: `tools/kit/test-distros.sh`, `docs/development.md`, `docs/install.md`
- Modify: `README.md`, `MODELS.md`, `CLAUDE.md`, `docs/backlog.md`

**Model:** `sonnet`

- [ ] **Step 1:** `test-distros.sh` runs the kit's `--check` and a transcription of the sample recording in the containers the spec lists, at most three at once, each with only the spec's system libraries installed. It prints one line per system and exits 1 if any fails.
- [ ] **Step 2:** Run it. Expected: all pass. Include one container with a broken `json` and `Thread` package on the default Tcl paths, which the kit must ignore, and check AlmaLinux 10, which has no libXss, by opening the window.
- [ ] **Step 3:** On the laptop, transcribe on the NPU from the kit. On the NVIDIA machine (`ssh gpu`, folder `/data/john/talkie-bench.4V9l7B`), transcribe on both GPUs from the kit.
- [ ] **Step 4:** Write `docs/install.md` (download, requirements, packages per distribution, `/dev/uinput`, Vulkan drivers) and `docs/development.md` (building the kit). README gets one short install section linking to them.
- [ ] **Step 5:** Commit `docs: install and build the kit`.

### Task 8: Web page

**Repository:** `/home/john/src/rkroll.com`. Its `apps/site/index.html` has uncommitted changes by the user (a Camera Layout card). Work in a separate worktree from `HEAD` and leave that file's changes alone; the controller joins the two.

**Files:**
- Create: `apps/site/talkie/index.html`, `apps/site/assets/talkie-icon.svg`
- Modify: `apps/site/index.html` (card, and the sentence saying every app needs a token), `docs/style-guide.md` (accent)

**Model:** `sonnet`

- [ ] **Step 1:** Write the page and card from `docs/style-guide.md`. Text comes from `docs/install.md`. The kit's size, version and SHA-256 come from the built file.
- [ ] **Step 2:** Screenshots at 1280, 980, 680 and 600 px. The user sees them before anything is deployed. Deploying and uploading the kit wait for the user's word.

After Task 8, the controller deletes this plan and its spec, keeping the design reasons that matter in `docs/development.md`, and lands.
